defmodule ElixirLolCode.Adapters.NotesStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.NotesStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  """
  @behaviour ElixirLolCode.Ports.NotesStore

  use Agent

  alias ElixirLolCode.Notes.Note

  def start_link(_opts \\ []),
    do: Agent.start_link(fn -> %{next_id: 1, notes: %{}} end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> %{next_id: 1, notes: %{}} end)

  @impl true
  def list_notes(puuid) when is_binary(puuid) do
    Agent.get(__MODULE__, fn state ->
      for {{^puuid, _, _}, note} <- state.notes, do: note
    end)
  end

  @impl true
  def put_note(%Note{} = note) do
    Agent.get_and_update(__MODULE__, fn state ->
      key = {note.puuid, note.champion, note.opponent}
      now = note.updated_at || DateTime.utc_now()

      saved =
        case Map.get(state.notes, key) do
          nil ->
            %{note | id: state.next_id, inserted_at: note.inserted_at || now, updated_at: now}

          existing ->
            %{existing | text: note.text, updated_at: now}
        end

      next_id = if saved.id == state.next_id, do: state.next_id + 1, else: state.next_id
      {{:ok, saved}, %{state | next_id: next_id, notes: Map.put(state.notes, key, saved)}}
    end)
  end

  @impl true
  def delete_note(puuid, id) when is_binary(puuid) and is_integer(id) do
    Agent.update(__MODULE__, fn state ->
      notes = Map.reject(state.notes, fn {_key, n} -> n.puuid == puuid and n.id == id end)
      %{state | notes: notes}
    end)
  end
end
