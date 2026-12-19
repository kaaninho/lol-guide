defmodule ElixirLolCode.MetaRetentionTest do
  # Globale Memory-Stores → nicht async.
  use ExUnit.Case, async: false

  @moduletag :capture_log

  alias ElixirLolCode.Adapters.{CrawlStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.Meta.Increment
  alias ElixirLolCode.MetaCrawl.MatchJob
  alias ElixirLolCode.MetaRetention
  alias ElixirLolCode.MetaRetention.{Run, Storage, Worker}

  setup do
    CrawlStoreMemory.reset()
    MetaStoreMemory.reset()
    :ok = MetaRetention.subscribe()
    :ok
  end

  defp count_game(match_id, patch) do
    :ok = MetaStoreMemory.ingest(%Increment{match_id: match_id, patch: patch, tier: "GOLD"})
  end

  defp seed do
    count_game("EUW1_1", "16.22")
    count_game("EUW1_2", "16.23")
    count_game("EUW1_3", "16.24")
    count_game("EUW1_4", "16.24")

    2 =
      CrawlStoreMemory.enqueue_matches([
        %MatchJob{match_id: "EUW1_3", region: "europe", tier: "GOLD"},
        %MatchJob{match_id: "EUW1_9", region: "europe", tier: "GOLD"}
      ])

    :ok = CrawlStoreMemory.finish_match("EUW1_3", :done)
  end

  test "run/2 deletes all but the newest two patches and old finished jobs" do
    seed()
    # „jetzt“ liegt 8 Tage nach dem Abschluss → der erledigte Job ist alt genug
    now = DateTime.add(DateTime.utc_now(), 8, :day)

    assert {:ok, %Run{deleted_patches: ["16.22"], deleted_matches: 1, deleted_jobs: 1} = run} =
             MetaRetention.run(now)

    assert run.at == now

    assert MetaStoreMemory.seen_match_ids(["EUW1_1", "EUW1_2", "EUW1_3", "EUW1_4"]) ==
             MapSet.new(["EUW1_2", "EUW1_3", "EUW1_4"])

    assert %{pending: 1, done: 0} = CrawlStoreMemory.counts()

    assert_receive {:meta_retention,
                    %Storage{patches: ["16.24", "16.23"], games: 3, last_run: ^run}}

    assert %Storage{last_run: ^run, db_bytes: 0} = MetaRetention.storage()
  end

  test "run/2 keeps everything that is young enough" do
    seed()

    assert {:ok, %Run{deleted_patches: [], deleted_matches: 0, deleted_jobs: 0}} =
             MetaRetention.run(DateTime.utc_now(), keep_patches: 3)

    assert length(MetaStoreMemory.patch_summary()) == 3
    assert %{done: 1} = CrawlStoreMemory.counts()
  end

  test "storage/0 without a previous run" do
    assert %Storage{patches: [], games: 0, last_run: nil, keep_patches: 2} =
             MetaRetention.storage()
  end

  test "the worker runs after the initial delay and then periodically" do
    seed()
    start_supervised!({Worker, initial_delay_ms: 0, interval_ms: 20, keep_patches: 1})

    assert_receive {:meta_retention, %Storage{patches: ["16.24"]}}
    # und noch einmal nach dem Intervall
    assert_receive {:meta_retention, %Storage{patches: ["16.24"]}}
  end

  test "the worker is not started in tests and the supervisor honours the switch" do
    alias ElixirLolCode.MetaCrawl.Supervisor, as: CrawlSupervisor

    assert {:ok, {_flags, []}} = CrawlSupervisor.init(enabled: false, retention: false)

    assert {:ok, {_flags, [%{id: Worker}]}} =
             CrawlSupervisor.init(enabled: false, retention: true)

    assert {:ok, {_flags, []}} = CrawlSupervisor.init(enabled: false)
    assert Process.whereis(Worker) == nil
  end
end
