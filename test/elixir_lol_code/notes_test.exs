defmodule ElixirLolCode.NotesTest do
  # Globaler NotesStoreMemory → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.NotesStoreMemory
  alias ElixirLolCode.Notes
  alias ElixirLolCode.Notes.Note

  setup do
    NotesStoreMemory.reset()
    :ok
  end

  test "save validates, stores and replaces by key" do
    assert {:ok, %Note{id: id, text: "Käfig abwarten"}} =
             Notes.save("P", %{
               "champion" => "Ahri",
               "opponent" => "Zed",
               "text" => "Käfig abwarten"
             })

    assert {:ok, %Note{id: ^id, text: "neu"}} =
             Notes.save("P", %{"champion" => "Ahri", "opponent" => "Zed", "text" => "neu"})

    assert {:error, :empty_text} = Notes.save("P", %{"champion" => "Ahri", "text" => ""})
    assert {:error, :unknown_champion} = Notes.save("P", %{"champion" => "Nope", "text" => "x"})
    assert [%Note{text: "neu"}] = Notes.list("P")
  end

  test "list is newest first, for_matchup orders by relevance, delete removes" do
    {:ok, general} = Notes.save("P", %{"champion" => "Ahri", "text" => "Ahri allgemein"})
    {:ok, _} = Notes.save("P", %{"opponent" => "Zed", "text" => "Zed allgemein"})

    {:ok, exact} =
      Notes.save("P", %{"champion" => "Ahri", "opponent" => "Zed", "text" => "exakt"})

    assert hd(Notes.list("P")).id == exact.id

    assert Notes.for_matchup("P", "Ahri", "Zed") |> Enum.map(& &1.text) ==
             ["exakt", "Zed allgemein", "Ahri allgemein"]

    assert Notes.for_matchup("P", "Ahri", nil) |> Enum.map(& &1.text) == ["Ahri allgemein"]
    assert Notes.matchup_index("P") == %{{"Ahri", "Zed"} => "exakt"}

    assert :ok = Notes.delete("P", general.id)
    assert Notes.for_matchup("P", "Ahri", nil) == []
    assert Notes.list("other") == []
  end
end
