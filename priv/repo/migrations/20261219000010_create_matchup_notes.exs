defmodule ElixirLolCode.Repo.Migrations.CreateMatchupNotes do
  use Ecto.Migration

  # Persönliche Notizen je Matchup. "Kein Champion" wird als "" gespeichert (nicht NULL),
  # damit der eindeutige Index auch für allgemeine Notizen greift.
  def change do
    create table(:matchup_notes) do
      add :puuid, :string, null: false
      add :champion, :string, null: false, default: ""
      add :opponent, :string, null: false, default: ""
      add :text, :text, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:matchup_notes, [:puuid, :champion, :opponent])
  end
end
