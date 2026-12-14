defmodule ElixirLolCode.LaneDetails.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.LaneDetailsFixtures

  alias ElixirLolCode.LaneDetails.{Core, LaneGame}

  @me "PUUID-ME"

  describe "derive/2 with the riot fixtures" do
    test "per-minute values and diffs, nil where no frame exists" do
      {game, timeline} = fixture_game(1, @me)

      assert {:ok, %LaneGame{} = lane} = Core.derive(game, timeline)

      assert %{
               match_id: "EUW1_7000000001",
               puuid: @me,
               champion_name: "Ahri",
               opponent_champion_name: "Zed",
               team_position: "MIDDLE",
               patch: "16.24",
               win: true
             } = lane

      assert length(lane.minutes) == 15
      assert Enum.map(lane.minutes, & &1.minute) == Enum.to_list(1..15)

      assert Enum.at(lane.minutes, 4) == %{
               minute: 5,
               gold: 2100,
               cs: 38,
               xp: 1900,
               gold_diff: 200,
               cs_diff: 3,
               xp_diff: 100
             }

      assert %{minute: 10, gold_diff: 600, cs_diff: 12, xp_diff: 400} = Enum.at(lane.minutes, 9)
      assert %{minute: 15, gold_diff: 1200, cs_diff: 20, xp_diff: 700} = Enum.at(lane.minutes, 14)

      # Keine Frames zwischen 0:00 und 5:00 → Minute 1–4 leer.
      assert %{minute: 2, gold: nil, gold_diff: nil, cs_diff: nil} = Enum.at(lane.minutes, 1)
    end

    test "diffs at 10/15 agree with Matches.Core" do
      for n <- [1, 2] do
        {game, timeline} = fixture_game(n, @me)
        {:ok, lane} = Core.derive(game, timeline)

        assert Enum.at(lane.minutes, 9).gold_diff == game.gold_diff_at_10
        assert Enum.at(lane.minutes, 14).gold_diff == game.gold_diff_at_15
        assert Enum.at(lane.minutes, 14).cs_diff == game.cs_diff_at_15
        assert Enum.at(lane.minutes, 14).xp_diff == game.xp_diff_at_15
        assert length(lane.deaths) == game.deaths_before_15
      end
    end

    test "deaths and kills before 15:00 with position and champions" do
      {game, timeline} = fixture_game(1, @me)
      {:ok, lane} = Core.derive(game, timeline)

      assert lane.deaths == [
               %{at_ms: 700_000, x: 6500, y: 6900, killer_champion: "Zed", participants: 1}
             ]

      assert lane.kills == [
               %{at_ms: 250_000, x: 7200, y: 7400, victim_champion: "Zed"},
               %{at_ms: 800_000, x: 8100, y: 7900, victim_champion: "Zed"}
             ]

      {game2, timeline2} = fixture_game(2, @me)
      {:ok, lane2} = Core.derive(game2, timeline2)
      assert Enum.map(lane2.deaths, & &1.at_ms) == [400_000, 850_000]
      assert lane2.win == false
    end

    test "the opponent's view mirrors the diffs" do
      {game, timeline} = fixture_game(1, "PUUID-OTHER")
      {:ok, lane} = Core.derive(game, timeline)

      assert %{gold_diff: -1200, cs_diff: -20} = Enum.at(lane.minutes, 14)
      assert Enum.map(lane.deaths, & &1.killer_champion) == ["Ahri", "Ahri"]
    end
  end

  describe "derive/2 edge cases" do
    test "remakes, missing opponent and missing timeline are skipped" do
      game = lane_player_game()
      timeline = timeline(frames: [frame(60_000)])

      assert Core.derive(%{game | remake: true}, timeline) == {:skip, :remake}

      assert Core.derive(%{game | opponent_puuid: nil, opponent_champion_name: nil}, timeline) ==
               {:skip, :no_opponent}

      assert Core.derive(game, nil) == {:skip, :no_timeline}
      assert Core.derive(game, %{"info" => %{}}) == {:skip, :invalid_timeline}
      assert Core.derive(game, %{"info" => %{"frames" => []}}) == {:skip, :invalid_timeline}
    end

    test "derivable?/1" do
      game = lane_player_game()
      assert Core.derivable?(game)
      refute Core.derivable?(%{game | remake: true})
      refute Core.derivable?(%{game | opponent_puuid: nil})
    end

    test "minutes beyond the game length are nil" do
      game = %{lane_player_game() | duration_seconds: 600}
      frames = for m <- 0..16, do: frame(m * 60_000 + 23, me: [gold: 500 + m * 300])
      {:ok, lane} = Core.derive(game, timeline(frames: frames))

      assert %{minute: 10, gold: 3500, gold_diff: 3000} = Enum.at(lane.minutes, 9)

      assert %{minute: 11, gold: nil, gold_diff: nil} = Enum.at(lane.minutes, 10)
    end

    test "metadata participants are used when info has no participant list" do
      frames = [frame(60_000, me: [gold: 900], opp: [gold: 800])]

      raw = %{
        "metadata" => %{"participants" => [@me, "PUUID-OPP"]},
        "info" => %{"frames" => frames}
      }

      {:ok, lane} = Core.derive(lane_player_game(), raw)
      assert %{minute: 1, gold: 900, gold_diff: 100} = hd(lane.minutes)
    end

    test "gank deaths count killer and assists, executions have no killer champion" do
      events = [
        kill_event(200_000, killer: 2, victim: 1, assists: [3]),
        kill_event(300_000, killer: 0, victim: 1, assists: []),
        kill_event(400_000, killer: 1, victim: 2, assists: [], position: nil),
        # nach 15:00 → zählt nicht
        kill_event(950_000, killer: 2, victim: 1, assists: [])
      ]

      {:ok, lane} = Core.derive(lane_player_game(), timeline(frames: [frame(0, events: events)]))

      assert [
               %{at_ms: 200_000, killer_champion: "Zed", participants: 2},
               %{at_ms: 300_000, killer_champion: nil, participants: 0}
             ] = lane.deaths

      assert [%{at_ms: 400_000, victim_champion: "Zed", x: nil, y: nil}] = lane.kills
    end
  end
end

defmodule ElixirLolCode.LaneDetails.CoreAggregationTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.LaneDetailsFixtures

  alias ElixirLolCode.LaneDetails.{Analysis, Core}

  @names %{"MonkeyKing" => "Wukong"}

  defp kinds(%Analysis{tips: tips}), do: Enum.map(tips, & &1.kind)
  defp tip(%Analysis{tips: tips}, kind), do: Enum.find(tips, &(&1.kind == kind))

  describe "champions/2 and opponents/3" do
    test "sorted by games, labels use display names" do
      games = [
        lane_game(1, []),
        lane_game(2, win: false),
        lane_game(3, champion_name: "MonkeyKing", opponent_champion_name: "Darius"),
        lane_game(4, opponent_champion_name: "Yasuo")
      ]

      assert [
               %{key: "Ahri", label: "Ahri", games: 3, wins: 2},
               %{key: "MonkeyKing", label: "Wukong", games: 1, wins: 1}
             ] = Core.champions(games, @names)

      assert [%{key: "Zed", games: 2}, %{key: "Yasuo", games: 1}] =
               Core.opponents(games, "Ahri", @names)

      assert length(Core.opponents(games, nil)) == 3
      assert Core.champions([]) == []
    end
  end

  describe "analyze/2" do
    test "averages per minute with number of games, filtered by champion and opponent" do
      games = [
        lane_game(1, gold_diffs: [100, 200], cs_diffs: [1], deaths: [{3, 1}]),
        lane_game(2, gold_diffs: [-100], xp_diffs: [50], deaths: [{3, 2}, {12, 1}]),
        lane_game(3, opponent_champion_name: "Yasuo", gold_diffs: [999]),
        lane_game(4, champion_name: "Syndra", gold_diffs: [999])
      ]

      analysis = Core.analyze(games, champion: "Ahri", opponent: "Zed")

      assert analysis.games == 2
      assert analysis.wins == 2

      assert [%{minute: 1, avg: +0.0, games: 2}, %{minute: 2, avg: 200.0, games: 1} | rest] =
               analysis.curves.gold

      assert %{minute: 15, avg: nil, games: 0} = List.last(rest)
      assert hd(analysis.curves.cs) == %{minute: 1, avg: 1.0, games: 1}
      assert hd(analysis.curves.xp) == %{minute: 1, avg: 50.0, games: 1}

      assert length(analysis.deaths_by_minute) == 15
      assert Enum.at(analysis.deaths_by_minute, 3) == %{minute: 3, deaths: 2}
      assert Enum.at(analysis.deaths_by_minute, 12) == %{minute: 12, deaths: 1}

      assert analysis.deaths_total == 3
      assert analysis.ganked_deaths == 1
      assert analysis.gank_share == 33.3
      assert analysis.avg_deaths == 1.5
      assert Enum.map(analysis.deaths, & &1.match_id) == ["EUW1_1", "EUW1_2", "EUW1_2"]

      assert Core.analyze(games, champion: "", opponent: "").games == 4
      assert Core.analyze(games, champion: "Ahri").games == 3
    end

    test "empty selection" do
      analysis = Core.analyze([], champion: "Ahri")

      assert %Analysis{games: 0, deaths_total: 0, gank_share: nil, avg_deaths: nil, tips: []} =
               analysis

      assert Enum.all?(analysis.curves.gold, &(&1.avg == nil and &1.games == 0))
    end
  end

  describe "tips" do
    test "no tips below the minimum number of games" do
      games =
        for n <- 1..4,
            do: lane_game(n, gold_diffs: List.duplicate(-900, 15), deaths: [{6, 3}, {7, 3}])

      assert Core.analyze(games, champion: "Ahri").tips == []
    end

    test "critical death window against an opponent" do
      deaths = [[{6, 1}], [{7, 1}], [{6, 1}], [{2, 1}], []]
      games = for {d, n} <- Enum.with_index(deaths), do: lane_game(n, deaths: d)

      analysis = Core.analyze(games, champion: "Ahri", opponent: "Zed")

      assert tip(analysis, :death_window).text =~
               "Du stirbst gegen Zed oft zwischen Minute 6 und 8 (3 von 4 Toden vor 15:00)"
    end

    test "no death window when deaths are spread out or too few" do
      spread = [[{1, 1}], [{4, 1}], [{8, 1}], [{12, 1}], []]
      games = for {d, n} <- Enum.with_index(spread), do: lane_game(n, deaths: d)
      refute :death_window in kinds(Core.analyze(games))

      few = [[{6, 1}], [{6, 1}], [{7, 1}], [], []]
      games = for {d, n} <- Enum.with_index(few), do: lane_game(n, deaths: d)
      refute :death_window in kinds(Core.analyze(games))
    end

    test "gold falls behind from the first minute of a lasting deficit" do
      diffs = [50, 20, -200, 10, -160, -200, -300, -350, -400, -420]
      games = for n <- 1..5, do: lane_game(n, gold_diffs: diffs)

      analysis = Core.analyze(games, champion: "MonkeyKing", champion_names: @names)
      assert analysis.tips == []

      games = for n <- 1..5, do: lane_game(n, champion_name: "MonkeyKing", gold_diffs: diffs)
      analysis = Core.analyze(games, champion: "MonkeyKing", champion_names: @names)

      assert tip(analysis, :gold_behind).text =~
               "Ab Minute 5 fällst du mit Wukong im Gold zurück (Ø -420 Gold bei Minute 10)"

      refute :gold_ahead in kinds(analysis)
    end

    test "only minutes with enough games count for the gold curve" do
      games =
        for(n <- 1..5, do: lane_game(n, gold_diffs: [0, 0, 0])) ++
          [lane_game(6, gold_diffs: [0, 0, 0, -5000])]

      refute :gold_behind in kinds(Core.analyze(games))
    end

    test "gold lead, cs deficit at 10, ganks and many deaths" do
      gold = List.duplicate(350, 15)
      cs = List.duplicate(-10, 15)
      deaths = [{4, 2}, {9, 3}, {11, 1}]
      games = for n <- 1..5, do: lane_game(n, gold_diffs: gold, cs_diffs: cs, deaths: deaths)

      analysis = Core.analyze(games)

      assert kinds(analysis) == [:gold_ahead, :cs_behind, :ganks, :many_deaths]
      assert tip(analysis, :gold_ahead).text =~ "Du gewinnst die Lane: Ø +350 Gold bei Minute 15"
      assert tip(analysis, :cs_behind).text =~ "Bei Minute 10 liegst du Ø 10 CS zurück"
      assert tip(analysis, :ganks).text =~ "66,7 % deiner Tode vor 15:00 sind Ganks"
      assert tip(analysis, :many_deaths).text =~ "Ø 3 Tode vor 15:00 pro Spiel"
    end

    test "below the thresholds there are no tips" do
      games =
        for n <- 1..5,
            do:
              lane_game(n,
                gold_diffs: List.duplicate(-100, 15),
                cs_diffs: List.duplicate(-7, 15),
                deaths: if(n <= 2, do: [{5, 2}, {9, 1}, {11, 1}], else: [])
              )

      assert Core.analyze(games).tips == []
    end
  end
end
