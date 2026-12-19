defmodule ElixirLolCode.Adapters.NotesStoreEcto.NoteRow do
  @moduledoc false
  # Adapter-Detail: eine Notiz (Tabelle `matchup_notes`, "" = kein Champion).
  use Ecto.Schema

  @timestamps_opts [type: :utc_datetime_usec]

  schema "matchup_notes" do
    field :puuid, :string
    field :champion, :string, default: ""
    field :opponent, :string, default: ""
    field :text, :string

    timestamps()
  end
end
