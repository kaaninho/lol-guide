defmodule ElixirLolCode.PickSnapshotStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.PickSnapshotStore`-Adapter.

      use ElixirLolCode.PickSnapshotStoreContract,
        store: ElixirLolCode.Adapters.PickSnapshotStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig
  (Ecto-Sandbox bzw. `PickSnapshotStoreMemory.reset/0` im `setup`).
  """

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      alias ElixirLolCode.PickFeedback.Snapshot

      @store unquote(store)

      defp contract_snapshot(attrs) do
        struct!(
          %Snapshot{
            puuid: "P1",
            champion: "Ahri",
            locked_at: ~U[2026-12-20 18:00:00.000000Z],
            role: "MIDDLE",
            opponent: "Zed",
            suggestions: [
              %{champion: "Lux", score: 55.5, kind: :pool},
              %{champion: "Malzahar", score: 54.0, kind: :counter},
              %{champion: "Ahri", score: 51.0, kind: :pool}
            ],
            rank: 3,
            score: 51.0,
            kind: :pool,
            ban: "Yasuo",
            ban_suggestions: ["Yasuo", "Zed"],
            ban_rank: 1
          },
          attrs
        )
      end

      describe "PickSnapshotStore contract (#{inspect(unquote(store))})" do
        test "unknown players have no snapshots" do
          assert @store.list_snapshots("P1", []) == []
        end

        test "stores a snapshot with all fields and returns it with an id" do
          assert {:ok, %Snapshot{id: id} = saved} = @store.put_snapshot(contract_snapshot([]))
          assert is_integer(id)

          assert [loaded] = @store.list_snapshots("P1", [])
          assert loaded.id == id
          assert loaded == saved
          assert DateTime.compare(loaded.locked_at, ~U[2026-12-20 18:00:00Z]) == :eq

          assert %Snapshot{
                   puuid: "P1",
                   champion: "Ahri",
                   role: "MIDDLE",
                   opponent: "Zed",
                   rank: 3,
                   score: 51.0,
                   kind: :pool,
                   ban: "Yasuo",
                   ban_suggestions: ["Yasuo", "Zed"],
                   ban_rank: 1
                 } = loaded

          assert loaded.suggestions == [
                   %{champion: "Lux", score: 55.5, kind: :pool},
                   %{champion: "Malzahar", score: 54.0, kind: :counter},
                   %{champion: "Ahri", score: 51.0, kind: :pool}
                 ]
        end

        test "optional fields may be empty" do
          {:ok, _} =
            @store.put_snapshot(
              contract_snapshot(
                role: nil,
                opponent: nil,
                rank: nil,
                score: nil,
                kind: nil,
                ban: nil,
                ban_suggestions: [],
                ban_rank: nil,
                suggestions: [%{champion: "Lux", score: 50.0, kind: :blind}]
              )
            )

          assert [
                   %Snapshot{
                     role: nil,
                     opponent: nil,
                     rank: nil,
                     score: nil,
                     kind: nil,
                     ban: nil,
                     ban_suggestions: [],
                     suggestions: [%{champion: "Lux", kind: :blind}]
                   }
                 ] = @store.list_snapshots("P1", [])
        end

        test "lists oldest first, per player, optionally since a time" do
          {:ok, late} =
            @store.put_snapshot(contract_snapshot(locked_at: ~U[2026-12-20 20:00:00.000000Z]))

          {:ok, early} =
            @store.put_snapshot(contract_snapshot(locked_at: ~U[2026-12-20 17:00:00.000000Z]))

          {:ok, _other} = @store.put_snapshot(contract_snapshot(puuid: "P2"))

          assert Enum.map(@store.list_snapshots("P1", []), & &1.id) == [early.id, late.id]

          assert Enum.map(
                   @store.list_snapshots("P1", since: ~U[2026-12-20 17:00:00.000000Z]),
                   & &1.id
                 ) == [early.id, late.id]

          assert Enum.map(
                   @store.list_snapshots("P1", since: ~U[2026-12-20 17:00:01.000000Z]),
                   & &1.id
                 ) == [late.id]

          assert [%Snapshot{puuid: "P2"}] = @store.list_snapshots("P2", [])
        end

        test "a snapshot with id replaces the stored one of the same player" do
          {:ok, first} = @store.put_snapshot(contract_snapshot([]))

          replacement = %{
            first
            | champion: "Lux",
              locked_at: ~U[2026-12-20 18:03:00.000000Z],
              rank: 1,
              score: 55.5
          }

          assert {:ok, %Snapshot{id: id, champion: "Lux"}} = @store.put_snapshot(replacement)
          assert id == first.id

          assert [%Snapshot{champion: "Lux", rank: 1, score: 55.5} = loaded] =
                   @store.list_snapshots("P1", [])

          assert DateTime.compare(loaded.locked_at, ~U[2026-12-20 18:03:00Z]) == :eq

          assert {:error, :not_found} = @store.put_snapshot(%{first | puuid: "P2"})
          assert {:error, :not_found} = @store.put_snapshot(%{first | id: first.id + 1000})
        end
      end
    end
  end
end
