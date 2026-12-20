defmodule ElixirLolCode.Adapters.PickSnapshotStoreEctoTest do
  use ElixirLolCode.DataCase, async: false

  use ElixirLolCode.PickSnapshotStoreContract,
    store: ElixirLolCode.Adapters.PickSnapshotStoreEcto

  alias ElixirLolCode.Adapters.PickSnapshotStoreEcto.SnapshotRow

  test "suggestion lists are stored as JSON text" do
    {:ok, _} = @store.put_snapshot(contract_snapshot([]))

    assert [%SnapshotRow{ban_suggestions: ~s(["Yasuo","Zed"]), kind: "pool"}] =
             Repo.all(SnapshotRow)
  end
end

defmodule ElixirLolCode.Adapters.PickSnapshotStoreMemoryContractTest do
  # Gleicher Vertrag gegen den In-Memory-Adapter: beide Adapter verhalten sich gleich.
  use ExUnit.Case, async: false

  use ElixirLolCode.PickSnapshotStoreContract,
    store: ElixirLolCode.Adapters.PickSnapshotStoreMemory

  setup do
    ElixirLolCode.Adapters.PickSnapshotStoreMemory.reset()
    :ok
  end
end
