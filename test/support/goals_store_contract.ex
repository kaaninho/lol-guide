defmodule ElixirLolCode.GoalsStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.GoalsStore`-Adapter.

      use ElixirLolCode.GoalsStoreContract, store: ElixirLolCode.Adapters.GoalsStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig
  (Ecto-Sandbox bzw. `GoalsStoreMemory.reset/0` im `setup`).
  """

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      alias ElixirLolCode.Goals.Goal

      @store unquote(store)

      defp contract_goal(attrs) do
        struct!(
          %Goal{
            puuid: "P1",
            kind: :cs_at_10,
            target: 70,
            created_at: ~U[2026-12-01 10:00:00.000000Z]
          },
          attrs
        )
      end

      describe "GoalsStore contract (#{inspect(unquote(store))})" do
        test "create assigns an id and keeps all fields" do
          assert {:ok, %Goal{id: id} = goal} =
                   @store.create_goal(
                     contract_goal(
                       kind: :kill_participation,
                       target: 55.5,
                       champion_name: "Ahri",
                       role: "MIDDLE",
                       retroactive: true
                     )
                   )

          assert is_integer(id)

          assert %Goal{
                   puuid: "P1",
                   kind: :kill_participation,
                   target: 55.5,
                   champion_name: "Ahri",
                   role: "MIDDLE",
                   archived: false,
                   retroactive: true
                 } = goal

          assert DateTime.compare(goal.created_at, ~U[2026-12-01 10:00:00Z]) == :eq
          assert @store.get_goal(id) == goal
        end

        test "unknown ids" do
          assert @store.get_goal(999_999) == nil
          assert @store.update_goal(999_999, %{archived: true}) == {:error, :not_found}
          assert @store.delete_goal(999_999) == :ok
        end

        test "list per player, oldest first, optional archived filter" do
          {:ok, later} =
            @store.create_goal(contract_goal(created_at: ~U[2026-12-03 10:00:00.000000Z]))

          {:ok, earlier} =
            @store.create_goal(
              contract_goal(kind: :deaths, target: 4, created_at: ~U[2026-12-02 10:00:00.000000Z])
            )

          {:ok, _other} = @store.create_goal(contract_goal(puuid: "P2"))
          {:ok, archived} = @store.update_goal(later.id, %{archived: true})

          assert Enum.map(@store.list_goals("P1", []), & &1.id) == [earlier.id, later.id]
          assert @store.list_goals("P1", archived: false) == [earlier]
          assert @store.list_goals("P1", archived: true) == [archived]
          assert @store.list_goals("P3", []) == []
        end

        test "update changes only the given fields, kind stays" do
          {:ok, goal} = @store.create_goal(contract_goal(champion_name: "Ahri"))

          assert {:ok, updated} =
                   @store.update_goal(goal.id, %{
                     target: 80,
                     champion_name: nil,
                     role: "TOP",
                     kind: :deaths
                   })

          assert %Goal{kind: :cs_at_10, target: 80.0, champion_name: nil, role: "TOP"} = updated
          assert @store.get_goal(goal.id) == updated
        end

        test "delete removes the goal" do
          {:ok, goal} = @store.create_goal(contract_goal([]))
          assert :ok = @store.delete_goal(goal.id)
          assert @store.get_goal(goal.id) == nil
          assert @store.list_goals("P1", []) == []
        end
      end
    end
  end
end
