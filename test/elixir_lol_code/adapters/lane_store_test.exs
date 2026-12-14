defmodule ElixirLolCode.Adapters.LaneStoreEctoTest do
  use ElixirLolCode.DataCase, async: false
  use ElixirLolCode.LaneStoreContract, store: ElixirLolCode.Adapters.LaneStoreEcto

  import ElixirLolCode.LaneDetailsFixtures

  alias ElixirLolCode.Adapters.LaneStoreEcto

  test "stores many games in one call" do
    games = for n <- 1..120, do: lane_game(n, [])
    assert :ok = LaneStoreEcto.store_lane_games("PUUID-ME", games, Enum.map(1..80, &"S#{&1}"))
    assert length(LaneStoreEcto.lane_games("PUUID-ME", [])) == 120
    assert MapSet.size(LaneStoreEcto.derived_match_ids("PUUID-ME")) == 200
  end
end

defmodule ElixirLolCode.Adapters.LaneStoreMemoryContractTest do
  # Gleicher Vertrag gegen den In-Memory-Adapter.
  use ExUnit.Case, async: false
  use ElixirLolCode.LaneStoreContract, store: ElixirLolCode.Adapters.LaneStoreMemory

  setup do
    ElixirLolCode.Adapters.LaneStoreMemory.reset()
    :ok
  end
end
