defmodule ElixirLolCode.Notes.Note do
  @moduledoc """
  Persönliche Notiz des Spielers `puuid` (nur Champion-bezogen, nichts über andere Spieler).

  - `champion`: eigener Champion (Data-Dragon-ID, z. B. `"Yasuo"`) oder `nil`
  - `opponent`: Lane-Gegner-Champion (Data-Dragon-ID) oder `nil`
  - Beide gesetzt = Notiz zum Matchup, nur `opponent` = gegen diesen Champion allgemein,
    nur `champion` = zum eigenen Champion allgemein (siehe `Notes.Core.kind/1`).
  - `text`: Klartext, höchstens `Notes.Core.max_length/0` Zeichen
  - `id`: vom Store vergeben (`nil` vor dem Speichern)

  Eindeutig je `{puuid, champion, opponent}`.
  """
  @enforce_keys [:puuid, :text]
  defstruct [:id, :puuid, :champion, :opponent, :text, :inserted_at, :updated_at]

  @type t :: %__MODULE__{
          id: integer() | nil,
          puuid: String.t(),
          champion: String.t() | nil,
          opponent: String.t() | nil,
          text: String.t(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }
end
