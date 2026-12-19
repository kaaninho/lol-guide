defmodule ElixirLolCode.Sync.AutoSchedulerTest do
  use ExUnit.Case, async: false

  @moduletag :capture_log

  import ElixirLolCode.SyncTestHelpers

  alias ElixirLolCode.Adapters.MatchStoreMemory
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Sync
  alias ElixirLolCode.Sync.{AutoScheduler, Status}

  setup do
    reset_sync!()
    on_exit(&reset_sync!/0)
    :ok
  end

  test "is disabled without an interval (test config)" do
    assert AutoScheduler.start_link(name: :disabled_scheduler) == :ignore
    assert Process.whereis(ElixirLolCode.Sync.AutoScheduler) == nil
  end

  test "set_interval/2 changes the interval at runtime" do
    pid =
      start_supervised!(
        {AutoScheduler, interval_ms: :timer.minutes(15), name: :interval_scheduler}
      )

    assert AutoScheduler.set_interval(:timer.minutes(5), :interval_scheduler) == :ok
    assert :sys.get_state(pid).interval_ms == :timer.minutes(5)
    assert AutoScheduler.set_interval(1_000, :not_running_scheduler) == {:error, :not_running}
  end

  test "periodically syncs auto-sync players" do
    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: "PUUID-ME",
        platform: "euw1",
        auto_sync: true
      })

    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{puuid: "PUUID-OFF", platform: "euw1"})

    Sync.subscribe("PUUID-ME")
    Sync.subscribe("PUUID-OFF")
    start_supervised!({AutoScheduler, interval_ms: 50, name: :test_scheduler})

    assert_receive {:sync_status, %Status{puuid: "PUUID-ME", state: :idle, stored_total: 2}},
                   2_000

    refute_received {:sync_status, %Status{puuid: "PUUID-OFF"}}
  end
end
