defmodule ElixirLolCode.Repo.Migrations.CreatePickSnapshots do
  use Ecto.Migration

  # Mitschrift der Champion-Auswahl im Moment des eigenen Locks („Wie gut ist der Picker?“).
  # Nur Champions und der eigene Spieler – keine Namen/PUUIDs anderer Spieler.
  # Vorschlagslisten als JSON-Text; die Zuordnung zum Spiel passiert beim Lesen.
  def change do
    create table(:pick_snapshots) do
      add :puuid, :string, null: false
      add :locked_at, :utc_datetime_usec, null: false
      add :role, :string
      add :opponent, :string
      add :champion, :string, null: false
      add :suggestions, :text, null: false, default: "[]"
      add :rank, :integer
      add :score, :float
      add :kind, :string
      add :ban, :string
      add :ban_suggestions, :text, null: false, default: "[]"
      add :ban_rank, :integer

      timestamps(type: :utc_datetime_usec)
    end

    create index(:pick_snapshots, [:puuid, :locked_at])
  end
end
