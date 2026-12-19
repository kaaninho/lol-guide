defmodule ElixirLolCode.SyncTest do
  # Globaler MatchStoreMemory, globale Worker und App-Env → nicht async.
  use ExUnit.Case, async: false

  @moduletag :capture_log

  import ElixirLolCode.SyncTestHelpers

  alias ElixirLolCode.Adapters.{MatchStoreMemory, RiotFake}
  alias ElixirLolCode.Sync
  alias ElixirLolCode.Sync.{Status, Worker}

  @puuid "PUUID-ME"

  # Riot-Adapter für Fehlerfälle: delegiert an RiotFake, außer für IDs in der
  # App-Env `:sync_test_failures` (%{{fun, match_id} => error}).
  defmodule FailingRiot do
    @behaviour ElixirLolCode.Ports.RiotApi
    alias ElixirLolCode.Adapters.RiotFake

    defp failure(fun, id),
      do: :elixir_lol_code |> Application.get_env(:sync_test_failures, %{}) |> Map.get({fun, id})

    @impl true
    def account_by_riot_id(g, t, r), do: RiotFake.account_by_riot_id(g, t, r)
    @impl true
    def summoner_by_puuid(p, pl), do: RiotFake.summoner_by_puuid(p, pl)
    @impl true
    def league_entries_by_puuid(p, pl), do: RiotFake.league_entries_by_puuid(p, pl)
    @impl true
    def league_entries_by_tier(pl, t, d, page),
      do: RiotFake.league_entries_by_tier(pl, t, d, page)

    @impl true
    def match_ids_by_puuid(p, r, c), do: RiotFake.match_ids_by_puuid(p, r, c)

    @impl true
    def match_ids_page(p, r, opts) do
      case failure(:match_ids_page, p) do
        nil -> RiotFake.match_ids_page(p, r, opts)
        error -> {:error, error}
      end
    end

    @impl true
    def match(id, r) do
      case failure(:match, id) do
        nil -> RiotFake.match(id, r)
        error -> {:error, error}
      end
    end

    @impl true
    def timeline(id, r) do
      case failure(:timeline, id) do
        nil -> RiotFake.timeline(id, r)
        error -> {:error, error}
      end
    end

    @impl true
    def active_game(p, pl), do: RiotFake.active_game(p, pl)
    @impl true
    def champion_masteries_top(p, pl, c), do: RiotFake.champion_masteries_top(p, pl, c)
    @impl true
    def champion_mastery_by_champion(p, pl, c),
      do: RiotFake.champion_mastery_by_champion(p, pl, c)
  end

  setup do
    reset_sync!()
    on_exit(&reset_sync!/0)
    :ok
  end

  defp use_failures(failures) do
    old = Application.fetch_env!(:elixir_lol_code, :riot_api)
    Application.put_env(:elixir_lol_code, :riot_api, FailingRiot)
    Application.put_env(:elixir_lol_code, :sync_test_failures, failures)

    on_exit(fn ->
      Application.put_env(:elixir_lol_code, :riot_api, old)
      Application.delete_env(:elixir_lol_code, :sync_test_failures)
    end)
  end

  defp track do
    Sync.subscribe(@puuid)
    {:ok, tracked} = Sync.track(@puuid, "Faker Fan", "EUW", "euw1")
    tracked
  end

  defp await_finished(timeout \\ 2_000) do
    assert_receive {:sync_status, %Status{state: state} = status}, timeout

    if state in [:idle, :error], do: status, else: await_finished(timeout)
  end

  describe "track/4" do
    test "upserts the tracked player and runs an incremental sync of Solo/Duo games" do
      tracked = track()
      assert tracked.game_name == "Faker Fan"
      assert tracked.platform == "euw1"

      assert %Status{state: :syncing, mode: :incremental} =
               (receive do
                  {:sync_status, s} -> s
                after
                  1_000 -> flunk("no status")
                end)

      assert %Status{state: :idle, mode: :incremental, fetched: 2, stored_total: 2, error: nil} =
               await_finished()

      # nur queue 420: EUW1_7000000003 (Flex) wird nicht gespeichert
      assert MatchStoreMemory.stored_match_ids(
               ~w(EUW1_7000000001 EUW1_7000000002 EUW1_7000000003)
             ) ==
               MapSet.new(~w(EUW1_7000000001 EUW1_7000000002))

      # alle Teilnehmer gespeichert, Timeline vorhanden
      assert [game | _] = MatchStoreMemory.player_games("PUUID-OTHER")
      assert game.queue_id == 420

      assert %{last_synced_at: %DateTime{}, backfill_done: false} =
               MatchStoreMemory.get_tracked_player(@puuid)
    end

    test "does not sync again right after a sync" do
      track()
      await_finished()

      {:ok, _} = Sync.track(@puuid, "Renamed", "EUW", "euw1")
      refute_receive {:sync_status, _}, 200
      assert MatchStoreMemory.get_tracked_player(@puuid).game_name == "Renamed"
    end

    test "one worker per player" do
      track()
      Sync.sync_now(@puuid)
      Sync.sync_now(@puuid)
      await_finished()

      assert [{pid, _}] = Registry.lookup(ElixirLolCode.Sync.Registry, @puuid)
      assert Worker.whereis(@puuid) == pid
      assert DynamicSupervisor.count_children(ElixirLolCode.Sync.WorkerSupervisor).active == 1
    end
  end

  describe "sync_now/1" do
    test "requires a tracked player" do
      assert {:error, :not_tracked} = Sync.sync_now("unknown")
      assert {:error, :not_tracked} = Sync.start_backfill("unknown")
    end

    test "second sync finds nothing new" do
      track()
      await_finished()

      assert :ok = Sync.sync_now(@puuid)
      assert %Status{state: :idle, fetched: 0, stored_total: 2} = await_finished()
    end
  end

  describe "start_backfill/1" do
    test "walks the whole history and marks the backfill done" do
      track()
      await_finished()

      assert :ok = Sync.start_backfill(@puuid)

      assert %Status{state: :backfilling, mode: :backfill, target: 1000} =
               (receive do
                  {:sync_status, s} -> s
                after
                  1_000 -> flunk("no status")
                end)

      assert %Status{state: :idle, mode: :backfill, stored_total: 2, backfill_done: true} =
               await_finished()

      assert %{backfill_done: true, backfilled_count: 2} =
               MatchStoreMemory.get_tracked_player(@puuid)
    end

    test "a backfill requested during an incremental run is run afterwards" do
      track()
      Sync.start_backfill(@puuid)

      assert %Status{mode: :incremental, state: :idle} = await_finished()
      assert %Status{mode: :backfill, state: :idle, backfill_done: true} = await_finished()
    end
  end

  describe "errors" do
    test "a failing match is skipped, a missing timeline stores nil" do
      use_failures(%{{:match, "EUW1_7000000002"} => {:http_error, 500}})
      track()

      assert %Status{state: :idle, fetched: 1, stored_total: 1} = await_finished()

      # EUW1_7000000001 hat eine Timeline, Timeline-Fehler werden toleriert:
      assert MatchStoreMemory.stored_match_ids(["EUW1_7000000001"]) |> MapSet.size() == 1
    end

    test "timeline errors store the match without timeline" do
      use_failures(%{{:timeline, "EUW1_7000000001"} => {:http_error, 503}})
      track()

      assert %Status{state: :idle, fetched: 2} = await_finished()

      [game] =
        MatchStoreMemory.player_games(@puuid) |> Enum.filter(&(&1.match_id == "EUW1_7000000001"))

      assert game.gold_diff_at_10 == nil
    end

    test "forbidden stops the run with an error status" do
      use_failures(%{{:match, "EUW1_7000000002"} => :forbidden})
      track()

      assert %Status{state: :error, error: :forbidden, fetched: 0} = await_finished()
      assert Sync.status(@puuid).state == :error
      assert MatchStoreMemory.get_tracked_player(@puuid).last_synced_at == nil
    end

    test "a failing id page stops the run with an error status" do
      use_failures(%{{:match_ids_page, @puuid} => :rate_limited})
      track()

      assert %Status{state: :error, error: :rate_limited} = await_finished()
    end
  end

  describe "default_player/0" do
    test "nil without tracked players, otherwise the preferred tracked player" do
      assert Sync.default_player() == nil

      for {puuid, auto_sync} <- [{"P-A", false}, {"P-B", true}] do
        MatchStoreMemory.upsert_tracked_player(%ElixirLolCode.Matches.TrackedPlayer{
          puuid: puuid,
          game_name: "Spieler " <> puuid,
          tag_line: "EUW",
          platform: "euw1",
          auto_sync: auto_sync
        })
      end

      assert %ElixirLolCode.Matches.TrackedPlayer{puuid: "P-B"} = Sync.default_player()
    end
  end

  describe "status/1 and set_auto_sync/2" do
    test "status without a worker comes from the store" do
      assert %Status{puuid: "nobody", state: :idle, stored_total: 0} = Sync.status("nobody")
    end

    test "status reflects the last run" do
      track()
      await_finished()
      assert %Status{state: :idle, stored_total: 2, auto_sync: false} = Sync.status(@puuid)
    end

    test "set_auto_sync toggles the flag and broadcasts it" do
      track()
      await_finished()

      assert {:ok, %Status{auto_sync: true}} = Sync.set_auto_sync(@puuid, true)
      assert_receive {:sync_status, %Status{auto_sync: true}}
      assert MatchStoreMemory.get_tracked_player(@puuid).auto_sync
      assert Sync.status(@puuid).auto_sync

      assert {:ok, %Status{auto_sync: false}} = Sync.set_auto_sync(@puuid, false)
      assert {:error, :not_tracked} = Sync.set_auto_sync("unknown", true)
    end
  end

  describe "sync_due_players/1" do
    test "syncs only due auto-sync players" do
      track()
      await_finished()
      {:ok, _} = Sync.set_auto_sync(@puuid, true)

      assert Sync.sync_due_players(:timer.minutes(15)) == []

      MatchStoreMemory.update_tracked_player(@puuid, %{
        last_synced_at: DateTime.add(DateTime.utc_now(), -20, :minute)
      })

      assert Sync.sync_due_players(:timer.minutes(15)) == [@puuid]
      assert %Status{state: :idle, mode: :incremental} = await_finished()
    end
  end

  test "RiotFake is the configured adapter in tests" do
    assert ElixirLolCode.Ports.RiotApi.impl() == RiotFake
  end

  describe "request_budget/1" do
    test "uses the routing region of the tracked player" do
      Sync.track("PUUID-ME", "Faker Fan", "EUW", "euw1")

      assert %ElixirLolCode.RateLimit.Budget{key: "europe", hour_capacity: capacity} =
               Sync.request_budget("PUUID-ME")

      assert capacity > 0
    end

    test "is nil for players that are not tracked" do
      assert Sync.request_budget("PUUID-UNKNOWN") == nil
    end
  end
end
