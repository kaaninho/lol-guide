defmodule ElixirLolCode.GoalsTest do
  # Globale Memory-Stores → nicht async.
  use ExUnit.Case, async: false

  import ElixirLolCode.LaneDetailsFixtures

  alias ElixirLolCode.Adapters.{GoalsStoreMemory, LaneStoreMemory, MatchStoreMemory}
  alias ElixirLolCode.Goals
  alias ElixirLolCode.Goals.{Goal, Progress, Result}

  @puuid "PUUID-ME"

  setup do
    MatchStoreMemory.reset()
    LaneStoreMemory.reset()
    GoalsStoreMemory.reset()
    :ok
  end

  # Spiel mit Timeline (CS 8/Min, Tod um 5:00) und Roh-Match (3 Kontrollwards).
  defp store_game(id, attrs \\ []) do
    game = lane_player_game([match_id: id, deaths: 1, kills: 2, assists: 3, cs: 200] ++ attrs)

    frames =
      for m <- 0..15 do
        events =
          if m == 5,
            do: [kill_event(300_000, killer: 2, victim: 1)],
            else: []

        frame(m * 60_000, me: [cs: m * 8], opp: [cs: m * 7], events: events)
      end

    raw_match = %{
      "info" => %{
        "participants" => [%{"puuid" => @puuid, "visionWardsBoughtInGame" => 3}]
      }
    }

    :ok = MatchStoreMemory.store_match(id, raw_match, timeline(frames: frames), [game])
    game
  end

  defp put_goal(kind, target, attrs \\ []) do
    {:ok, goal} =
      GoalsStoreMemory.create_goal(
        struct!(
          %Goal{puuid: @puuid, kind: kind, target: target, created_at: ~U[2026-11-01 00:00:00Z]},
          attrs
        )
      )

    goal
  end

  describe "create/update/archive/delete" do
    test "create validates and stores with the current time" do
      assert {:ok, %Goal{id: id, kind: :deaths, target: 3.0, created_at: created}} =
               Goals.create(@puuid, %{"kind" => "deaths", "target" => "3"})

      assert DateTime.diff(DateTime.utc_now(), created) < 5
      assert [%Goal{id: ^id}] = Goals.list(@puuid)

      assert {:error, %{target: _}} = Goals.create(@puuid, %{"kind" => "deaths", "target" => ""})
    end

    test "update, archive, restore and delete only own goals" do
      goal = put_goal(:deaths, 4)

      assert {:ok, %Goal{target: 2.0, champion_name: "Ahri"}} =
               Goals.update(@puuid, goal.id, %{"target" => "2", "champion_name" => "Ahri"})

      assert {:error, %{target: _}} = Goals.update(@puuid, goal.id, %{"target" => "x"})
      assert {:error, :not_found} = Goals.update("OTHER", goal.id, %{"target" => "2"})
      assert {:error, :not_found} = Goals.archive("OTHER", goal.id)

      assert {:ok, %Goal{archived: true}} = Goals.archive(@puuid, goal.id)
      assert Goals.list(@puuid, archived: false) == []
      assert {:ok, %Goal{archived: false}} = Goals.restore(@puuid, goal.id)

      assert {:error, :not_found} = Goals.delete("OTHER", goal.id)
      assert :ok = Goals.delete(@puuid, goal.id)
      assert Goals.list(@puuid) == []
    end
  end

  describe "overview/1" do
    test "evaluates every goal kind from game, timeline and raw match" do
      store_game("EUW1_A", ended_at: ~U[2026-11-03 18:30:00Z], deaths: 2, cs: 240)
      store_game("EUW1_B", ended_at: ~U[2026-11-02 18:30:00Z], deaths: 6, cs: 150)

      cs10 = put_goal(:cs_at_10, 75)
      wards = put_goal(:control_wards, 2)
      early = put_goal(:no_death_before, 6)
      deaths = put_goal(:deaths, 4)
      archived = put_goal(:cs_per_min, 7, archived: true)

      overview = Goals.overview(@puuid)

      assert [%Progress{goal: ^cs10} = p_cs, p_wards, p_early, p_deaths] = overview.active
      assert p_wards.goal == wards
      assert p_early.goal == early
      assert p_deaths.goal == deaths
      assert overview.archived == [archived]
      assert overview.champions == [{"Ahri", "Ahri"}]

      # CS @10 aus der Timeline: 80 ≥ 75 (beide Spiele), abgeleitet, nicht gespeichert
      assert [%Result{status: :met, value: 80}, %Result{status: :met}] = p_cs.results
      assert LaneStoreMemory.lane_games(@puuid, []) == []

      assert Enum.map(p_wards.results, &{&1.status, &1.value}) == [met: 3, met: 3]

      assert Enum.map(p_early.results, &{&1.status, &1.value}) == [
               missed: 300_000,
               missed: 300_000
             ]

      assert Enum.map(p_deaths.results, & &1.status) == [:met, :missed]
      assert p_deaths.rate_10 == %{met: 1, measured: 2, rate: 50.0}
      assert p_deaths.current_streak == 1
    end

    test "goals count from their creation; retroactive adds earlier games" do
      store_game("EUW1_OLD", ended_at: ~U[2026-11-02 18:30:00Z])
      store_game("EUW1_NEW", ended_at: ~U[2026-11-05 18:30:00Z])

      put_goal(:deaths, 4, created_at: ~U[2026-11-04 00:00:00Z])
      put_goal(:deaths, 4, created_at: ~U[2026-11-04 00:00:00Z], retroactive: true)

      assert [plain, retro] = Goals.overview(@puuid).active
      assert Enum.map(plain.results, & &1.match_id) == ["EUW1_NEW"]

      assert Enum.map(retro.results, &{&1.match_id, &1.before_goal?}) == [
               {"EUW1_NEW", false},
               {"EUW1_OLD", true}
             ]

      assert retro.baseline == %{met: 1, measured: 1, rate: 100.0}
    end

    test "stored lane games are used, games without timeline are not measurable" do
      game = lane_player_game(match_id: "EUW1_NO_TL", ended_at: ~U[2026-11-03 18:30:00Z])
      MatchStoreMemory.put_games([game])
      put_goal(:cs_at_10, 50)
      put_goal(:control_wards, 1)

      assert [cs, wards] = Goals.overview(@puuid).active
      assert [%Result{status: :unmeasurable}] = cs.results
      assert [%Result{status: :unmeasurable}] = wards.results
      assert cs.rate_10.rate == nil

      lane = %{
        lane_game(1, match_id: "EUW1_NO_TL", puuid: @puuid)
        | minutes: [%{minute: 10, cs: 55}]
      }

      :ok = LaneStoreMemory.store_lane_games(@puuid, [lane], [])

      assert [cs, _wards] = Goals.overview(@puuid).active
      assert [%Result{status: :met, value: 55}] = cs.results
    end

    test "restriction to champion and role" do
      store_game("EUW1_AHRI", ended_at: ~U[2026-11-03 18:30:00Z])

      store_game("EUW1_ZED",
        ended_at: ~U[2026-11-04 18:30:00Z],
        champion_name: "Zed",
        team_position: "TOP"
      )

      put_goal(:deaths, 4, champion_name: "Ahri")
      put_goal(:deaths, 4, role: "TOP")

      assert [ahri, top] = Goals.overview(@puuid).active
      assert Enum.map(ahri.results, & &1.match_id) == ["EUW1_AHRI"]
      assert Enum.map(top.results, & &1.match_id) == ["EUW1_ZED"]
    end
  end

  describe "active_progress/1 and game_results/2" do
    test "dashboard progress only for active goals" do
      store_game("EUW1_A", ended_at: ~U[2026-11-03 18:30:00Z])
      put_goal(:deaths, 4, archived: true)
      assert Goals.active_progress(@puuid) == []

      goal = put_goal(:deaths, 4)

      assert [%Progress{goal: ^goal, rate_10: %{met: 1, measured: 1}}] =
               Goals.active_progress(@puuid)
    end

    test "a game against the active goals that apply to it" do
      store_game("EUW1_A", ended_at: ~U[2026-11-03 18:30:00Z], deaths: 5)
      deaths = put_goal(:deaths, 4)
      cs10 = put_goal(:cs_at_10, 70, created_at: ~U[2026-12-01 00:00:00Z])
      put_goal(:deaths, 4, champion_name: "Zed")
      put_goal(:deaths, 9, archived: true)

      assert {:ok,
              [
                {^deaths, %Result{status: :missed, value: 5}},
                {^cs10, %Result{status: :met, value: 80}}
              ]} =
               Goals.game_results(@puuid, "EUW1_A")

      assert {:error, :not_found} = Goals.game_results(@puuid, "EUW1_UNKNOWN")
    end
  end
end
