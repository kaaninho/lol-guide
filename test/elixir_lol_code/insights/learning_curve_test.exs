defmodule ElixirLolCode.Insights.LearningCurveTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Insights.{Filter, LearningCurve}

  @start ~U[2026-01-05 20:00:00Z]

  # Spiele eines Champions mit den gegebenen Ergebnissen (true = Sieg), chronologisch ab `offset`
  # Stunden nach @start.
  defp series(champion, results, offset \\ 0, attrs \\ []) do
    results
    |> Enum.with_index()
    |> Enum.map(fn {win, index} ->
      game(
        [
          champion_name: champion,
          win: win,
          started_at: DateTime.add(@start, (offset + index) * 3600, :second)
        ] ++ attrs
      )
    end)
  end

  defp pattern(cycle, count), do: cycle |> Stream.cycle() |> Enum.take(count)

  defp champion(curve, key), do: Enum.find(curve.champions, &(&1.key == key))

  describe "number_games/1" do
    test "numbers games per champion chronologically, without remakes" do
      [a1, a2, a3] = series("Ahri", [true, false, true])
      [s1] = series("Syndra", [true], 10)
      remake = game(champion_name: "Ahri", remake: true, started_at: @start)
      no_start = game(champion_name: "Syndra", started_at: nil)

      numbered = LearningCurve.number_games([s1, no_start, a3, remake, a1, a2])

      assert Enum.map(numbered, fn {n, game} -> {n, game.match_id} end) == [
               {1, a1.match_id},
               {2, a2.match_id},
               {3, a3.match_id},
               {1, s1.match_id},
               {2, no_start.match_id}
             ]
    end
  end

  describe "bucket_for/1 and buckets/0" do
    test "maps game numbers to experience buckets" do
      assert LearningCurve.bucket_for(1) == {1, 3}
      assert LearningCurve.bucket_for(3) == {1, 3}
      assert LearningCurve.bucket_for(4) == {4, 6}
      assert LearningCurve.bucket_for(10) == {7, 10}
      assert LearningCurve.bucket_for(11) == {11, 20}
      assert LearningCurve.bucket_for(35) == {21, 35}
      assert LearningCurve.bucket_for(50) == {36, 50}
      assert LearningCurve.bucket_for(51) == {51, nil}
      assert LearningCurve.bucket_for(400) == {51, nil}
      assert length(LearningCurve.buckets()) == 7
    end
  end

  describe "moving_average/2" do
    test "trailing window, nil before the first full window" do
      assert LearningCurve.moving_average([true, true, false, false, true, true]) ==
               [nil, nil, nil, nil, 60.0, 60.0]

      assert LearningCurve.moving_average([true, false], 5) == [nil, nil]
      assert LearningCurve.moving_average([true, false, true], 2) == [nil, 50.0, 50.0]
      assert LearningCurve.moving_average([]) == []
    end
  end

  describe "build/3 buckets" do
    test "rows per bucket with KDA, CS/min, deaths and lane diffs" do
      games =
        series("Ahri", pattern([true, false], 12), 0,
          kills: 4,
          deaths: 2,
          assists: 6,
          cs: 210,
          gold_diff_at_15: 300,
          cs_diff_at_10: 4
        )

      curve = LearningCurve.build(games, games, champion_names: %{"Ahri" => "Ahri"})
      ahri = champion(curve, "Ahri")

      assert Enum.map(ahri.buckets, & &1.key) == [{1, 3}, {4, 6}, {7, 10}, {11, 20}]

      assert Enum.map(ahri.buckets, & &1.label) == [
               "Spiel 1–3",
               "Spiel 4–6",
               "Spiel 7–10",
               "Spiel 11–20"
             ]

      assert Enum.map(ahri.buckets, & &1.games) == [3, 3, 4, 2]

      [first | _] = ahri.buckets
      assert first.wins == 2
      assert first.win_rate == 66.7
      assert first.confidence > 0
      assert first.metrics.kda == 5.0
      assert first.metrics.avg_deaths == 2.0
      assert first.metrics.cs_per_min == 7.0
      assert first.metrics.avg_gold_diff_at_15 == 300.0
      assert first.metrics.avg_cs_diff_at_10 == 4.0
      assert ahri.overall.games == 12
    end

    test "lane diffs are nil without timeline data, 51+ bucket for veterans" do
      games = series("Ahri", List.duplicate(true, 52))
      ahri = LearningCurve.build(games, games) |> champion("Ahri")

      last = List.last(ahri.buckets)
      assert last.key == {51, nil}
      assert last.label == "Spiel 51+"
      assert last.games == 2
      assert last.metrics.avg_gold_diff_at_15 == nil
    end

    test "the selection keeps the numbering of the whole history" do
      games = series("Ahri", pattern([true, false], 12))
      selection = Enum.take(games, -2)

      ahri = LearningCurve.build(games, selection) |> champion("Ahri")

      assert Enum.map(ahri.buckets, & &1.key) == [{11, 20}]
      assert Enum.map(ahri.points, & &1.n) == [11, 12]
      assert ahri.overall.games == 2
    end

    test "points carry the moving win rate; champions sorted by games" do
      games = series("Ahri", [true, true, false, false, true, true]) ++ series("Lux", [true], 20)
      curve = LearningCurve.build(games, games)

      assert Enum.map(curve.champions, & &1.key) == ["Ahri", "Lux"]

      assert Enum.map(champion(curve, "Ahri").points, & &1.moving_win_rate) ==
               [nil, nil, nil, nil, 60.0, 60.0]

      assert curve.baseline_win_rate == 71.4
    end

    test "empty input" do
      curve = LearningCurve.build([], [])
      assert curve.champions == []
      assert curve.baseline_win_rate == nil
      assert curve.new_vs_habit.new == nil
    end
  end

  describe "build/3 assessment" do
    test "too few games → neutral text" do
      games = series("Yasuo", [true, false, true])
      yasuo = LearningCurve.build(games, games) |> champion("Yasuo")

      assert %{status: :too_few, tone: :neutral, played_in: nil, text: text} = yasuo.assessment
      assert text =~ "Zu wenige Spiele mit Yasuo"
    end

    test "fewer than 10 games → learning phase" do
      games = series("Yasuo", List.duplicate(true, 7))
      yasuo = LearningCurve.build(games, games) |> champion("Yasuo")

      assert %{status: :learning, tone: :neutral, text: text} = yasuo.assessment
      assert text == "Mit Yasuo noch in der Lernphase – erst 7 Spiele (Einschätzung ab 10)."
    end

    test "settled: turning point between weak early and strong later games" do
      # Spiel 1–10: nur 4 und 8 gewonnen (20 %), danach Muster S S S N (75 %).
      early = Enum.map(1..10, &(&1 in [4, 8]))
      late = pattern([true, true, true, false], 20)
      ahri = series("Ahri", pattern([true, false], 40), 100)
      games = series("Yasuo", early ++ late) ++ ahri

      curve = LearningCurve.build(games, games)
      yasuo = champion(curve, "Yasuo")

      assert curve.baseline_win_rate == 52.9
      assert %{status: :settled, played_in: 11, tone: :positive, text: text} = yasuo.assessment

      assert text ==
               "Mit Yasuo stieg deine Winrate von 20 % (Spiel 1–10) auf 70 % (ab Spiel 21) " <>
                 "– eingespielt nach ca. 11 Spielen."
    end

    test "settled: a noisy 5-game window does not push the turning point to the end" do
      # 15 schwache Spiele (20 %), danach 120 Spiele mit 60 % in Fünferblöcken S S N S N –
      # der gleitende 5er-Schnitt fällt immer wieder auf 40 %, die Winrate ab Spiel 16 bleibt 60 %.
      early = Enum.map(1..15, &(rem(&1, 5) == 0))
      late = pattern([true, true, false, true, false], 120)
      ahri = series("Ahri", pattern([true, false], 100), 200)
      games = series("Yasuo", early ++ late) ++ ahri

      yasuo = LearningCurve.build(games, games) |> champion("Yasuo")

      assert %{status: :settled, played_in: played_in} = yasuo.assessment
      assert played_in <= 16
    end

    test "a hot streak at the end of a long history is not the turning point" do
      # 100 Spiele mit 40 %, 100 mit 56 %, dann 20 mit 80 %.
      results =
        pattern([true, true, false, false, false], 100) ++
          pattern(
            [
              true,
              false,
              true,
              false,
              true,
              false,
              true,
              false,
              true,
              true,
              true,
              false,
              true,
              false,
              true,
              false,
              true,
              false,
              true,
              false,
              true,
              false,
              true,
              true,
              false
            ],
            100
          ) ++
          pattern([true, true, true, true, false], 20)

      games = series("Yasuo", results) ++ series("Ahri", pattern([true, false], 100), 300)
      yasuo = LearningCurve.build(games, games) |> champion("Yasuo")

      assert %{status: :settled, played_in: played_in} = yasuo.assessment
      assert played_in <= 165
    end

    test "no turning point when later games drop back below the average" do
      early = Enum.map(1..10, &(&1 == 5))
      good = pattern([true, true, true, false], 20)
      bad = List.duplicate(false, 20)
      ahri = series("Ahri", pattern([true, false], 60), 100)
      games = series("Yasuo", early ++ good ++ bad) ++ ahri

      yasuo = LearningCurve.build(games, games) |> champion("Yasuo")

      assert yasuo.assessment.played_in == nil
    end

    test "rising trend without a stable level → still learning" do
      early = Enum.map(1..10, &(&1 == 5))
      late = [true, true, false, true, true, false, true, true, false, true]

      games =
        series("Yasuo", early ++ late) ++
          series("Ahri", pattern([true, true, true, true, false], 50), 100)

      yasuo = LearningCurve.build(games, games) |> champion("Yasuo")

      assert %{status: :learning, played_in: nil, text: text} = yasuo.assessment
      assert text =~ "stieg deine Winrate von 10 % (Spiel 1–10) auf 70 % (ab Spiel 11)"
      assert text =~ "zuletzt im Aufwind (letzte 10 Spiele: 70 %, davor 10 %)"
    end

    test "plateau: no rise over the last 20 games" do
      games =
        series("Yasuo", pattern([true, false], 30)) ++
          series("Ahri", pattern([true, true, true, false, false], 50), 100)

      yasuo = LearningCurve.build(games, games) |> champion("Yasuo")

      assert %{status: :plateau, tone: :neutral, text: text} = yasuo.assessment
      assert text =~ "lag deine Winrate bei 50 % (Spiel 1–10) und 50 % (ab Spiel 21)"
      assert text =~ "Plateau, seit 20 Spielen kein Anstieg (letzte 20 Spiele: 50 %)"
    end

    test "below the overall average without a trend → learning" do
      games =
        series("Yasuo", pattern([true, false], 12)) ++
          series("Ahri", pattern([true, true, true, true, false], 50), 100)

      yasuo = LearningCurve.build(games, games) |> champion("Yasuo")

      assert %{status: :learning, text: text} = yasuo.assessment
      assert text =~ "noch nicht stabil auf deinem Gesamtschnitt"
    end
  end

  describe "new champions vs. habit picks" do
    test "first 5 games on new champions vs. games from 11 on" do
      results = Enum.map(1..15, &(&1 > 10 or &1 == 3))

      games =
        series("Yasuo", results) ++ series("Zed", results, 50) ++ series("Ahri", [true], 100)

      curve = LearningCurve.build(games, games)

      assert %{new: new, habit: habit, tone: :negative, text: text} = curve.new_vs_habit
      assert {new.games, new.wins, habit.games, habit.wins} == {11, 3, 10, 10}
      assert text =~ "Deine ersten 5 Spiele auf neuen Champions: 27 % (11 Spiele)"
      assert text =~ "lieber im Normal Game üben?"
    end

    test "too few games → neutral" do
      games = series("Yasuo", List.duplicate(true, 15))
      curve = LearningCurve.build(games, games)

      assert %{new: nil, habit: nil, tone: :neutral, text: text} = curve.new_vs_habit
      assert text =~ "Zu wenige Spiele für den Vergleich"
    end
  end

  describe "summary/1" do
    test "combines the comparison with the fastest settled champion" do
      early = Enum.map(1..10, &(&1 in [4, 8]))
      late = pattern([true, true, true, false], 20)
      zed = Enum.map(1..15, &(&1 > 10 or &1 == 3))

      games =
        series("Yasuo", early ++ late) ++
          series("Zed", zed, 50) ++ series("Ahri", pattern([true, false], 40), 100)

      summary = games |> LearningCurve.build(games) |> LearningCurve.summary()

      assert [compare, fastest] = summary
      assert compare.tone == :negative
      assert compare.text =~ "Deine ersten 5 Spiele auf neuen Champions"

      assert fastest == %{
               tone: :positive,
               text: "Am schnellsten eingespielt: Yasuo (nach ca. 11 Spielen)"
             }
    end

    test "too few games → neutral" do
      games = series("Yasuo", [true, true])

      assert [%{tone: :neutral, text: "Zu wenige Spiele für eine Lernkurve" <> _}] =
               games |> LearningCurve.build(games) |> LearningCurve.summary()
    end
  end

  describe "visible/2" do
    test "applies minimum games and search to the champions" do
      games = series("Ahri", List.duplicate(true, 4)) ++ series("Lux", [true], 20)
      curve = LearningCurve.build(games, games)

      assert {[%{key: "Ahri"}], 1} = LearningCurve.visible(curve.champions, %Filter{})
      assert {[_, _], 0} = LearningCurve.visible(curve.champions, %Filter{min_games: 1})

      assert {[%{key: "Lux"}], 0} =
               LearningCurve.visible(curve.champions, %Filter{min_games: 1, search: "lu"})
    end
  end
end
