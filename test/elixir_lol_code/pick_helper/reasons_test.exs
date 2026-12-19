defmodule ElixirLolCode.PickHelper.ReasonsTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Meta.{MatchupView, Source}
  alias ElixirLolCode.PickHelper.{Core, Reasons}

  @names %{"Veigar" => "Veigar", "MonkeyKing" => "Wukong", "Ahri" => "Ahri"}

  defp view(champion, opponent, games, wins, opts \\ []) do
    %MatchupView{
      champion: champion,
      role: "MIDDLE",
      opponent: opponent,
      source: %Source{
        patches: ["16.24"],
        tiers: ~w(SILVER GOLD),
        games: games,
        min_games: 30,
        low_sample?: Keyword.get(opts, :low_sample?, false)
      },
      games: games,
      wins: wins,
      win_rate: Float.round(wins / games * 100, 1)
    }
  end

  defp pick(versus, meta, opts \\ []) do
    Core.pick(%{
      champion: Keyword.get(opts, :champion, "Ahri"),
      opponent: "Veigar",
      role: "MIDDLE",
      versus: versus,
      champion_record: Keyword.get(opts, :champion_record, {5, 10}),
      baseline: Keyword.get(opts, :baseline, 50.0),
      meta: meta
    })
  end

  defp lane(gold, games, cs \\ nil),
    do: %{gold_15: gold, gold_15_games: games, cs_10: cs, cs_10_games: if(cs, do: games, else: 0)}

  describe "for_pick/3 – matchup sentence" do
    test "own record plus meta" do
      [first | _] = Reasons.for_pick(pick({3, 4}, view("Ahri", "Veigar", 380, 205)), nil, @names)
      assert first == "Deine Bilanz gegen Veigar: 3/1 (75 %) – plus Meta 54 % aus 380 Spielen."
    end

    test "honest with very few own games" do
      [first | _] = Reasons.for_pick(pick({1, 1}, view("Ahri", "Veigar", 380, 205)), nil, @names)

      assert first ==
               "Deine Bilanz gegen Veigar: 1/0 (nur 1 Spiel) – zählt kaum, vor allem Meta 54 % aus 380 Spielen."
    end

    test "only meta data, also with a thin meta sample" do
      [first | _] = Reasons.for_pick(pick({0, 0}, view("Ahri", "Veigar", 1234, 666)), nil, @names)

      assert first ==
               "Nur Meta-Daten: Ahri gewinnt 54 % gegen Veigar aus 1.234 Spielen – du hast das Duell noch nie gespielt."

      [thin | _] =
        Reasons.for_pick(pick({0, 0}, view("Ahri", "Veigar", 12, 7, low_sample?: true)))

      assert thin =~ "aus nur 12 Spielen"
    end

    test "own games only, without meta data" do
      assert [first | _] = Reasons.for_pick(pick({3, 4}, nil), nil, @names)

      assert first ==
               "Deine Bilanz gegen Veigar: 3/1 (75 %) – nur eigene Spiele, keine Meta-Daten zum Duell."

      assert [thin | _] = Reasons.for_pick(pick({0, 2}, nil), nil, @names)
      assert thin =~ "0/2 (nur 2 Spiele) – keine Meta-Daten zum Duell, wenig belastbar."
    end

    test "no data at all" do
      assert [text] =
               Reasons.for_pick(
                 pick({0, 0}, nil, champion: "MonkeyKing", champion_record: {5, 10}),
                 nil,
                 @names
               )

      assert text == "Keine Daten zum Duell gegen Veigar – Rang nur aus deiner Stärke mit Wukong."
    end
  end

  describe "for_pick/3 – comfort and lane phase" do
    test "comfort pick with own win rate and role" do
      p =
        pick({0, 0}, view("Ahri", "Veigar", 380, 192), champion_record: {18, 30}, baseline: 50.0)

      assert p.comfort == 3.0
      assert "Comfort-Pick: 60 % in 30 Spielen auf der Mid-Lane." in Reasons.for_pick(p)
    end

    test "weaker on the champion mentions the own average" do
      p = pick({0, 0}, view("Ahri", "Veigar", 380, 192), champion_record: {6, 20}, baseline: 55.0)

      assert "Mit Ahri läuft es insgesamt schwächer: 30 % in 20 Spielen auf der Mid-Lane (dein Schnitt 55 %)." in Reasons.for_pick(
               p
             )
    end

    test "little experience below 3 games, no sentence for neutral comfort" do
      p = pick({0, 0}, view("Ahri", "Veigar", 380, 192), champion_record: {1, 2})
      assert "Wenig Erfahrung: erst 2 Spiele mit Ahri auf der Mid-Lane." in Reasons.for_pick(p)

      neutral = pick({0, 0}, view("Ahri", "Veigar", 380, 192), champion_record: {5, 10})
      assert length(Reasons.for_pick(neutral)) == 1
    end

    test "lane phase strong, difficult or even – only from 2 games on" do
      p = pick({3, 4}, view("Ahri", "Veigar", 380, 205))

      assert "In der Lane-Phase stark: Ø +420 Gold @15, +6,5 CS @10 gegen Veigar (4 Spiele)." in Reasons.for_pick(
               p,
               lane(420, 4, 6.5),
               @names
             )

      assert "Lane-Phase schwierig: Ø −310 Gold @15 gegen Veigar (3 Spiele)." in Reasons.for_pick(
               p,
               lane(-310, 3),
               @names
             )

      assert Enum.any?(
               Reasons.for_pick(p, lane(40, 2)),
               &(&1 =~ "Lane-Phase ausgeglichen: Ø +40")
             )

      refute Enum.any?(Reasons.for_pick(p, lane(900, 1)), &(&1 =~ "Lane-Phase"))
    end

    test "most important first, at most 3" do
      # Lane −810 → Gewicht 8,1; Matchup 57,4 → 7,4; Comfort +3,0.
      p = pick({3, 4}, view("Ahri", "Veigar", 380, 205), champion_record: {18, 30})
      reasons = Reasons.for_pick(p, lane(-810, 4), @names)

      assert length(reasons) == 3
      assert [lane_text, matchup_text, comfort_text] = reasons
      assert lane_text =~ "Lane-Phase schwierig"
      assert matchup_text =~ "Deine Bilanz"
      assert comfort_text =~ "Comfort-Pick"
    end
  end

  describe "for_counter/2" do
    test "never played: worth a try in a normal game" do
      counter = Core.counter(view("Ahri", "Veigar", 412, 231), "Veigar", "MIDDLE", {0, 0})

      assert Reasons.for_counter(counter, @names) == [
               "Meta-Konter: 56 % aus 412 Spielen gegen Veigar – du hast ihn noch nie gespielt; lohnt sich zum Üben im Normal Game."
             ]
    end

    test "played a few times" do
      counter = Core.counter(view("Ahri", "Veigar", 412, 231), "Veigar", "MIDDLE", {1, 2})
      [text] = Reasons.for_counter(counter)

      assert text =~
               "du hast ihn erst 2-mal auf der Mid-Lane gespielt (1/1); erst im Normal Game üben."
    end
  end

  describe "lane/4" do
    test "averages the stored diffs of the matchup in the role, ignoring missing values" do
      games = [
        game(
          champion_name: "Ahri",
          opponent_champion_name: "Veigar",
          gold_diff_at_15: 500,
          cs_diff_at_10: 6
        ),
        game(
          champion_name: "Ahri",
          opponent_champion_name: "veigar",
          gold_diff_at_15: 300,
          cs_diff_at_10: 3
        ),
        game(
          champion_name: "Ahri",
          opponent_champion_name: "Veigar",
          gold_diff_at_15: nil,
          cs_diff_at_10: nil
        ),
        game(
          champion_name: "Ahri",
          opponent_champion_name: "Veigar",
          gold_diff_at_15: 9000,
          remake: true
        ),
        game(
          champion_name: "Ahri",
          opponent_champion_name: "Veigar",
          gold_diff_at_15: 9000,
          team_position: "TOP"
        ),
        game(champion_name: "Ahri", opponent_champion_name: "Zed", gold_diff_at_15: 9000)
      ]

      assert Reasons.lane(games, "Ahri", "Veigar", "MIDDLE") ==
               %{gold_15: 400, gold_15_games: 2, cs_10: 4.5, cs_10_games: 2}

      assert %{gold_15: nil, gold_15_games: 0} = Reasons.lane([], "Ahri", "Veigar", "MIDDLE")
    end
  end

  test "build/1 attaches reasons to pool picks and counters" do
    games =
      for i <- 1..4 do
        game(
          champion_name: "Ahri",
          team_position: "MIDDLE",
          win: i <= 3,
          opponent_champion_name: "Veigar",
          gold_diff_at_15: 400
        )
      end

    result =
      Core.build(%{
        games: games,
        opponent: "Veigar",
        role: "MIDDLE",
        meta_matchups: [view("Ahri", "Veigar", 380, 205), view("MonkeyKing", "Veigar", 412, 231)],
        names: @names
      })

    assert [%{champion: "Ahri", reasons: [_ | _] = reasons}] = result.picks
    assert Enum.any?(reasons, &(&1 =~ "Deine Bilanz gegen Veigar: 3/1"))
    assert Enum.any?(reasons, &(&1 =~ "In der Lane-Phase stark: Ø +400 Gold @15"))
    assert [%{champion: "MonkeyKing", reasons: [counter_text]}] = result.counters
    assert counter_text =~ "Meta-Konter: 56 % aus 412 Spielen gegen Veigar"
  end
end
