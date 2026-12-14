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
