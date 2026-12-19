defmodule ElixirLolCode.RankHistoryTest do
  # Globale Memory-Adapter und App-Env → nicht async.
  use ExUnit.Case, async: false

  @moduletag :capture_log

  alias ElixirLolCode.Adapters.{MatchStoreMemory, RankHistoryStoreMemory}
  alias ElixirLolCode.Matches.{PlayerGame, TrackedPlayer}
  alias ElixirLolCode.{Profiles, RankHistory}
  alias ElixirLolCode.Profiles.RankedEntry
  alias ElixirLolCode.RankHistory.{Chart, Snapshot}
  alias ElixirLolCode.Sync.{Runner, Status}

  @puuid "PUUID-ME"
  @t0 ~U[2026-12-01 10:00:00.000000Z]

  # Riot-Adapter, dessen League-Abfrage fehlschlägt (Rest wie RiotFake).
  defmodule LeagueFailingRiot do
    @behaviour ElixirLolCode.Ports.RiotApi
    alias ElixirLolCode.Adapters.RiotFake

    @impl true
    def account_by_riot_id(g, t, r), do: RiotFake.account_by_riot_id(g, t, r)
    @impl true
    def summoner_by_puuid(p, pl), do: RiotFake.summoner_by_puuid(p, pl)
    @impl true
    def league_entries_by_puuid(_p, _pl) do
      case Application.get_env(:elixir_lol_code, :rank_history_test_league) do
        :raise -> raise "boom"
        error -> {:error, error}
      end
    end

    @impl true
    def league_entries_by_tier(pl, t, d, page),
      do: RiotFake.league_entries_by_tier(pl, t, d, page)

    @impl true
    def match_ids_by_puuid(p, r, c), do: RiotFake.match_ids_by_puuid(p, r, c)
    @impl true
    def match_ids_page(p, r, opts), do: RiotFake.match_ids_page(p, r, opts)
    @impl true
    def match(id, r), do: RiotFake.match(id, r)
    @impl true
    def timeline(id, r), do: RiotFake.timeline(id, r)
    @impl true
    def active_game(p, pl), do: RiotFake.active_game(p, pl)
    @impl true
    def champion_masteries_top(p, pl, c), do: RiotFake.champion_masteries_top(p, pl, c)
    @impl true
    def champion_mastery_by_champion(p, pl, c),
      do: RiotFake.champion_mastery_by_champion(p, pl, c)
  end

  setup do
    ElixirLolCode.SyncTestHelpers.reset_sync!()
    RankHistoryStoreMemory.reset()
    :ok
  end

  defp at(hours), do: DateTime.add(@t0, hours * 3600, :second)

  defp entry(lp, opts \\ []) do
    %RankedEntry{
      queue: Keyword.get(opts, :queue, :solo_duo),
      tier: "GOLD",
      rank: "II",
      league_points: lp,
      wins: Keyword.get(opts, :wins, 10),
      losses: 10,
      win_rate: 50.0
    }
  end

  defp use_league_failure(failure) do
    old = Application.fetch_env!(:elixir_lol_code, :riot_api)
    Application.put_env(:elixir_lol_code, :riot_api, LeagueFailingRiot)
    Application.put_env(:elixir_lol_code, :rank_history_test_league, failure)

    on_exit(fn ->
      Application.put_env(:elixir_lol_code, :riot_api, old)
      Application.delete_env(:elixir_lol_code, :rank_history_test_league)
    end)
  end

  defp track! do
    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: @puuid,
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1"
      })
  end

  describe "record_entries/3" do
    test "stores a snapshot per ranked queue only when something changed" do
      assert :ok = RankHistory.record_entries(@puuid, [entry(10), entry(5, queue: :flex)], at(0))
      assert :ok = RankHistory.record_entries(@puuid, [entry(10), entry(5, queue: :flex)], at(1))
      assert :ok = RankHistory.record_entries(@puuid, [entry(30, wins: 11)], at(2))

      assert [%{league_points: 10, recorded_at: t0}, %{league_points: 30}] =
               RankHistoryStoreMemory.snapshots(@puuid, :solo_duo, [])

      assert t0 == at(0)
      assert [%{league_points: 5}] = RankHistoryStoreMemory.snapshots(@puuid, :flex, [])
    end

    test "ignores unranked and other queues" do
      unranked = %RankedEntry{queue: :solo_duo, tier: nil, wins: 0, losses: 0, win_rate: 0.0}
      other = %{entry(10) | queue: {:other, "CHERRY"}}
      assert :ok = RankHistory.record_entries(@puuid, [unranked, other], at(0))
      assert RankHistoryStoreMemory.snapshots(@puuid, :solo_duo, []) == []
    end
  end

  describe "record_from_riot/2" do
    test "fetches league entries and records solo/duo and flex" do
      assert :ok = RankHistory.record_from_riot(@puuid, "euw1")

      assert %Snapshot{tier: "GOLD", rank: "II", league_points: 67} =
               RankHistoryStoreMemory.latest_snapshot(@puuid, :solo_duo)

      assert %Snapshot{tier: "SILVER", rank: "I", league_points: 12} =
               RankHistoryStoreMemory.latest_snapshot(@puuid, :flex)
    end

    test "reports but never raises on Riot errors" do
      use_league_failure(:rate_limited)
      assert {:error, :rate_limited} = RankHistory.record_from_riot(@puuid, "euw1")

      Application.put_env(:elixir_lol_code, :rank_history_test_league, :raise)
      assert {:error, {:exception, "boom"}} = RankHistory.record_from_riot(@puuid, "euw1")
      assert RankHistoryStoreMemory.snapshots(@puuid, :solo_duo, []) == []
    end
  end

  describe "chart/2 and charts/1" do
    test "builds charts from stored snapshots and games in the period" do
      RankHistory.record_entries(@puuid, [entry(10)], at(0))
      RankHistory.record_entries(@puuid, [entry(60, wins: 13)], at(10))

      games =
        for {h, patch} <- [{-5, "16.22"}, {1, "16.23"}, {2, "16.23"}, {3, "16.24"}] do
          %PlayerGame{
            match_id: "M#{h}",
            puuid: @puuid,
            queue_id: 420,
            patch: patch,
            started_at: DateTime.add(at(h), -600, :second),
            ended_at: at(h),
            win: true
          }
        end

      MatchStoreMemory.put_games(games)

      assert %{solo_duo: %Chart{} = solo, flex: %Chart{points: []}} = RankHistory.charts(@puuid)
      assert solo.enough_data?
      assert solo.delta_lp == 50
      # nur Spiele ab der ersten Aufnahme: Wechsel 16.23 → 16.24 und 3 Siege in Folge
      assert [%{kind: :patch, patch: "16.24"}, %{kind: :win_streak, count: 3}] = solo.markers
    end
  end

  describe "hooks" do
    test "loading a profile records a snapshot" do
      assert {:ok, _profile} = Profiles.fetch_profile("Some Player#EUW", "euw1")

      assert %Snapshot{league_points: 67} =
               RankHistoryStoreMemory.latest_snapshot(@puuid, :solo_duo)

      assert %Snapshot{league_points: 12} = RankHistoryStoreMemory.latest_snapshot(@puuid, :flex)
    end

    test "a sync run records a snapshot at the end" do
      track!()
      assert %Status{state: :idle} = Runner.run(@puuid, :incremental, fn _ -> :ok end)
      assert %Snapshot{tier: "GOLD"} = RankHistoryStoreMemory.latest_snapshot(@puuid, :solo_duo)
    end

    test "a failing league request does not fail the sync" do
      track!()
      use_league_failure(:rate_limited)

      assert %Status{state: :idle, error: nil, fetched: 2} =
               Runner.run(@puuid, :incremental, fn _ -> :ok end)

      Application.put_env(:elixir_lol_code, :rank_history_test_league, :raise)
      assert %Status{state: :idle, error: nil} = Runner.run(@puuid, :incremental, fn _ -> :ok end)
      assert RankHistoryStoreMemory.latest_snapshot(@puuid, :solo_duo) == nil
    end
  end
end
