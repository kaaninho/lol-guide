defmodule ElixirLolCode.NotesStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.NotesStore`-Adapter.

      use ElixirLolCode.NotesStoreContract, store: ElixirLolCode.Adapters.NotesStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig
  (Ecto-Sandbox bzw. `NotesStoreMemory.reset/0` im `setup`).
  """

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      alias ElixirLolCode.Notes.Note

      @store unquote(store)

      defp contract_note(attrs) do
        struct!(
          %Note{puuid: "P1", text: "Text", updated_at: ~U[2026-12-19 10:00:00.000000Z]},
          attrs
        )
      end

      describe "NotesStore contract (#{inspect(unquote(store))})" do
        test "unknown players have no notes" do
          assert @store.list_notes("P1") == []
        end

        test "stores all three kinds and returns them with ids" do
          assert {:ok, %Note{id: id1} = matchup} =
                   @store.put_note(
                     contract_note(champion: "Yasuo", opponent: "Veigar", text: "Käfig abwarten")
                   )

          assert {:ok, %Note{id: id2}} = @store.put_note(contract_note(opponent: "Veigar"))
          assert {:ok, %Note{id: id3}} = @store.put_note(contract_note(champion: "Yasuo"))

          assert is_integer(id1) and is_integer(id2) and is_integer(id3)
          assert Enum.uniq([id1, id2, id3]) == [id1, id2, id3]

          assert %Note{
                   puuid: "P1",
                   champion: "Yasuo",
                   opponent: "Veigar",
                   text: "Käfig abwarten"
                 } = matchup

          notes = @store.list_notes("P1")
          assert length(notes) == 3

          assert Enum.sort(Enum.map(notes, &{&1.champion, &1.opponent})) ==
                   Enum.sort([{"Yasuo", "Veigar"}, {nil, "Veigar"}, {"Yasuo", nil}])
        end

        test "same key replaces text and updated_at, keeps id and inserted_at" do
          {:ok, first} =
            @store.put_note(contract_note(champion: "Yasuo", opponent: "Veigar", text: "alt"))

          later = ~U[2026-12-20 08:00:00.000000Z]

          {:ok, second} =
            @store.put_note(
              contract_note(champion: "Yasuo", opponent: "Veigar", text: "neu", updated_at: later)
            )

          assert second.id == first.id
          assert second.text == "neu"
          assert DateTime.compare(second.updated_at, later) == :eq
          assert DateTime.compare(second.inserted_at, first.inserted_at) == :eq
          assert [%Note{text: "neu"}] = @store.list_notes("P1")
        end

        test "general notes with the same champion are unique too" do
          {:ok, a} = @store.put_note(contract_note(opponent: "Veigar", text: "eins"))
          {:ok, b} = @store.put_note(contract_note(opponent: "Veigar", text: "zwei"))
          assert a.id == b.id
          assert [%Note{text: "zwei", champion: nil}] = @store.list_notes("P1")
        end

        test "players are separate" do
          {:ok, _} = @store.put_note(contract_note(champion: "Ahri"))
          {:ok, _} = @store.put_note(contract_note(puuid: "P2", champion: "Ahri", text: "P2"))

          assert [%Note{puuid: "P1"}] = @store.list_notes("P1")
          assert [%Note{puuid: "P2", text: "P2"}] = @store.list_notes("P2")
        end

        test "delete removes only the given note of the player and is idempotent" do
          {:ok, keep} = @store.put_note(contract_note(champion: "Ahri"))
          {:ok, gone} = @store.put_note(contract_note(champion: "Zed"))

          assert :ok = @store.delete_note("P2", gone.id)
          assert length(@store.list_notes("P1")) == 2

          assert :ok = @store.delete_note("P1", gone.id)
          assert :ok = @store.delete_note("P1", gone.id)
          assert [%Note{id: id}] = @store.list_notes("P1")
          assert id == keep.id
        end
      end
    end
  end
end
