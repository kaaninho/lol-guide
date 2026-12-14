defmodule ElixirLolCode.Adapters.RankHistoryStoreEctoTest do
  use ElixirLolCode.DataCase, async: false
  use ElixirLolCode.RankHistoryStoreContract, store: ElixirLolCode.Adapters.RankHistoryStoreEcto

  alias ElixirLolCode.Adapters.RankHistoryStoreEcto
  alias ElixirLolCode.Adapters.RankHistoryStoreEcto.SnapshotRow

  test "stores the queue as Riot queueType" do
    assert :ok = RankHistoryStoreEcto.record_snapshot(snap(0, queue: :flex))
    assert [%SnapshotRow{queue: "RANKED_FLEX_SR", tier: "GOLD"}] = Repo.all(SnapshotRow)
  end

  test "pads second-precision timestamps" do
    snapshot = snap(0, recorded_at: ~U[2026-12-01 10:00:00Z])
    assert :ok = RankHistoryStoreEcto.record_snapshot(snapshot)

    assert %{recorded_at: ~U[2026-12-01 10:00:00.000000Z]} =
             RankHistoryStoreEcto.latest_snapshot("PUUID-ME", :solo_duo)
  end
end

defmodule ElixirLolCode.Adapters.RankHistoryStoreMemoryContractTest do
  # Gleicher Vertrag gegen den In-Memory-Adapter: beide Adapter verhalten sich gleich.
  use ExUnit.Case, async: false
  use ElixirLolCode.RankHistoryStoreContract, store: ElixirLolCode.Adapters.RankHistoryStoreMemory

  setup do
    ElixirLolCode.Adapters.RankHistoryStoreMemory.reset()
    :ok
  end
end
