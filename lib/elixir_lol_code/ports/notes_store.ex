defmodule ElixirLolCode.Ports.NotesStore do
  @moduledoc """
  Port für persönliche Matchup-Notizen (`ElixirLolCode.Notes.Note`, Tabelle `matchup_notes`).
  Adapter: `ElixirLolCode.Adapters.NotesStoreEcto` (SQLite) und
  `ElixirLolCode.Adapters.NotesStoreMemory` (Tests).

  Der Adapter speichert nur; Validierung und Auswahl liegen in `ElixirLolCode.Notes.Core`.
  Eine Notiz ist eindeutig je `{puuid, champion, opponent}` (`nil` = kein Champion).
  """

  alias ElixirLolCode.Notes.Note

  @doc "Alle Notizen eines Spielers (Reihenfolge nicht festgelegt)."
  @callback list_notes(puuid :: String.t()) :: [Note.t()]

  @doc """
  Speichert eine Notiz. Gibt es für `{puuid, champion, opponent}` schon eine, werden
  `text` und `updated_at` ersetzt (`id` und `inserted_at` bleiben). Liefert die gespeicherte
  Notiz mit `id`.
  """
  @callback put_note(Note.t()) :: {:ok, Note.t()} | {:error, term()}

  @doc "Löscht die Notiz `id` des Spielers (fehlt sie, trotzdem `:ok`)."
  @callback delete_note(puuid :: String.t(), id :: integer()) :: :ok | {:error, term()}

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :notes_store)
end
