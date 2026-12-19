defmodule ElixirLolCode.Adapters.NotesStoreEcto do
  @moduledoc """
  SQLite-Adapter für `ElixirLolCode.Ports.NotesStore` (Tabelle `matchup_notes`).
  `nil`-Champions werden als `""` gespeichert, damit der eindeutige Index
  `{puuid, champion, opponent}` auch für allgemeine Notizen greift. Nur Übersetzung.
  """
  @behaviour ElixirLolCode.Ports.NotesStore

  import Ecto.Query

  alias ElixirLolCode.Adapters.NotesStoreEcto.NoteRow
  alias ElixirLolCode.Notes.Note
  alias ElixirLolCode.Repo

  @impl true
  def list_notes(puuid) when is_binary(puuid) do
    NoteRow
    |> where([n], n.puuid == ^puuid)
    |> Repo.all()
    |> Enum.map(&to_note/1)
  end

  @impl true
  def put_note(%Note{} = note) do
    now = usec(note.updated_at || DateTime.utc_now())

    row = %{
      puuid: note.puuid,
      champion: note.champion || "",
      opponent: note.opponent || "",
      text: note.text,
      inserted_at: usec(note.inserted_at || now),
      updated_at: now
    }

    Repo.insert_all(NoteRow, [row],
      on_conflict: {:replace, [:text, :updated_at]},
      conflict_target: [:puuid, :champion, :opponent]
    )

    NoteRow
    |> where(
      [n],
      n.puuid == ^row.puuid and n.champion == ^row.champion and n.opponent == ^row.opponent
    )
    |> Repo.one()
    |> case do
      nil -> {:error, :not_saved}
      saved -> {:ok, to_note(saved)}
    end
  rescue
    error in [Exqlite.Error, Ecto.ChangeError, ArgumentError] -> {:error, error}
  end

  @impl true
  def delete_note(puuid, id) when is_binary(puuid) and is_integer(id) do
    NoteRow
    |> where([n], n.puuid == ^puuid and n.id == ^id)
    |> Repo.delete_all()

    :ok
  end

  defp to_note(%NoteRow{} = row) do
    %Note{
      id: row.id,
      puuid: row.puuid,
      champion: blank_to_nil(row.champion),
      opponent: blank_to_nil(row.opponent),
      text: row.text,
      inserted_at: row.inserted_at,
      updated_at: row.updated_at
    }
  end

  defp usec(%DateTime{microsecond: {us, _}} = dt), do: %{dt | microsecond: {us, 6}}

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value
end
