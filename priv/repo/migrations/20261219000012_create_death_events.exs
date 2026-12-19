defmodule ElixirLolCode.Repo.Migrations.CreateDeathEvents do
  use Ecto.Migration

  def change do
    # Ein Vermerk pro bearbeitetem Spiel und Spieler (auch ohne Tod bzw. übersprungen).
    create table(:death_event_games, primary_key: false) do
      add :match_id, :string, primary_key: true
      add :puuid, :string, primary_key: true
      # false = übersprungen (Remake, ohne brauchbare Timeline)
      add :analyzed, :boolean, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    # Ein eigener Tod (aus CHAMPION_KILL der Timeline); `seq` = Reihenfolge im Spiel.
    create table(:death_events, primary_key: false) do
      add :match_id, :string, primary_key: true
      add :puuid, :string, primary_key: true
      add :seq, :integer, primary_key: true
      add :at_ms, :integer, null: false
      add :x, :integer
      add :y, :integer
      add :team_id, :integer
      add :killer_champion, :string
      add :enemies, :integer, null: false
      add :allies_nearby, :integer
      add :traded, :boolean, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:death_events, [:puuid])
  end
end
