defmodule ElixirLolCode.Adapters.GoalsStoreEctoTest do
  use ElixirLolCode.DataCase, async: false
  use ElixirLolCode.GoalsStoreContract, store: ElixirLolCode.Adapters.GoalsStoreEcto

  alias ElixirLolCode.Adapters.GoalsStoreEcto
  alias ElixirLolCode.Adapters.GoalsStoreEcto.GoalRow

  test "stores the kind as text" do
    {:ok, goal} = GoalsStoreEcto.create_goal(contract_goal(kind: :no_death_before, target: 8))
    assert %GoalRow{kind: "no_death_before", target: 8.0} = Repo.get(GoalRow, goal.id)
  end

  test "rows with unknown kinds are skipped" do
    now = DateTime.utc_now()

    Repo.insert_all(GoalRow, [
      %{
        puuid: "P1",
        kind: "gibts_nicht",
        target: 1.0,
        archived: false,
        retroactive: false,
        created_at: now,
        inserted_at: now,
        updated_at: now
      }
    ])

    assert GoalsStoreEcto.list_goals("P1", []) == []
  end
end

defmodule ElixirLolCode.Adapters.GoalsStoreMemoryContractTest do
  # Gleicher Vertrag gegen den In-Memory-Adapter: beide Adapter verhalten sich gleich.
  use ExUnit.Case, async: false
  use ElixirLolCode.GoalsStoreContract, store: ElixirLolCode.Adapters.GoalsStoreMemory

  setup do
    ElixirLolCode.Adapters.GoalsStoreMemory.reset()
    :ok
  end
end
