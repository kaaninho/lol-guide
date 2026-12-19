defmodule ElixirLolCode.Adapters.DeathStoreEctoTest do
  use ElixirLolCode.DataCase, async: false
  use ElixirLolCode.DeathStoreContract, store: ElixirLolCode.Adapters.DeathStoreEcto

  import ElixirLolCode.DeathsFixtures

  alias ElixirLolCode.Adapters.DeathStoreEcto

  test "stores many games and deaths in one call" do
    games =
      for n <- 1..120 do
        game_deaths("EUW1_#{n}", for(m <- 1..6, do: death("EUW1_#{n}", m, [])))
      end

    assert :ok = DeathStoreEcto.store_game_deaths("PUUID-ME", games, Enum.map(1..80, &"S#{&1}"))

    stored = DeathStoreEcto.game_deaths("PUUID-ME", [])
    assert length(stored) == 120
    assert stored |> Enum.flat_map(& &1.deaths) |> length() == 720
    assert MapSet.size(DeathStoreEcto.processed_match_ids("PUUID-ME")) == 200
  end
end

defmodule ElixirLolCode.Adapters.DeathStoreMemoryContractTest do
  # Gleicher Vertrag gegen den In-Memory-Adapter.
  use ExUnit.Case, async: false
  use ElixirLolCode.DeathStoreContract, store: ElixirLolCode.Adapters.DeathStoreMemory

  setup do
    ElixirLolCode.Adapters.DeathStoreMemory.reset()
    :ok
  end
end
