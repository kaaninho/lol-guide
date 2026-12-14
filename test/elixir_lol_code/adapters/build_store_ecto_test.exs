defmodule ElixirLolCode.Adapters.BuildStoreEctoTest do
  use ElixirLolCode.DataCase, async: false
  use ElixirLolCode.BuildStoreContract, store: ElixirLolCode.Adapters.BuildStoreEcto

  alias ElixirLolCode.Adapters.BuildStoreEcto

  test "stores many builds in one call" do
    builds = for n <- 1..1200, do: build(match_id: "EUW1_#{n}")
    assert :ok = BuildStoreEcto.store_builds(builds)
    assert MapSet.size(BuildStoreEcto.derived_match_ids("PUUID-ME")) == 1200
  end
end

defmodule ElixirLolCode.Adapters.BuildStoreMemoryContractTest do
  # Gleicher Vertrag gegen den In-Memory-Adapter: beide Adapter verhalten sich gleich.
  use ExUnit.Case, async: false
  use ElixirLolCode.BuildStoreContract, store: ElixirLolCode.Adapters.BuildStoreMemory

  setup do
    ElixirLolCode.Adapters.BuildStoreMemory.reset()
    :ok
  end
end
