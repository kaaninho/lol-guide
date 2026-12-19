defmodule ElixirLolCode.Adapters.NotesStoreEctoTest do
  use ElixirLolCode.DataCase, async: false
  use ElixirLolCode.NotesStoreContract, store: ElixirLolCode.Adapters.NotesStoreEcto

  alias ElixirLolCode.Adapters.NotesStoreEcto
  alias ElixirLolCode.Adapters.NotesStoreEcto.NoteRow

  test "general notes are stored with an empty champion, not NULL" do
    {:ok, _} = NotesStoreEcto.put_note(contract_note(opponent: "Veigar"))
    assert [%NoteRow{champion: "", opponent: "Veigar"}] = Repo.all(NoteRow)
  end
end

defmodule ElixirLolCode.Adapters.NotesStoreMemoryContractTest do
  # Gleicher Vertrag gegen den In-Memory-Adapter: beide Adapter verhalten sich gleich.
  use ExUnit.Case, async: false
  use ElixirLolCode.NotesStoreContract, store: ElixirLolCode.Adapters.NotesStoreMemory

  setup do
    ElixirLolCode.Adapters.NotesStoreMemory.reset()
    :ok
  end
end
