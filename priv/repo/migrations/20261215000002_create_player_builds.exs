defmodule ElixirLolCode.Repo.Migrations.CreatePlayerBuilds do
  use Ecto.Migration

  # Abgeleitete Builds (aus matches.raw_match/raw_timeline), eine Zeile pro Match und
  # getracktem Spieler. Listen werden als JSON-Text gespeichert.
  def change do
    create table(:player_builds) do
      add :match_id, :string, null: false
      add :puuid, :string, null: false
      add :champion_name, :string
      add :opponent_champion_name, :string
      add :team_position, :string
      add :win, :boolean
      add :patch, :string
      add :ended_at, :utc_datetime_usec
      add :keystone, :integer
      add :primary_style, :integer
      add :secondary_style, :integer
      add :items, {:array, :integer}, null: false, default: "[]"
      add :item_purchases, {:array, :integer}, null: false, default: "[]"
      add :summoner_spells, {:array, :integer}, null: false, default: "[]"
      add :skill_order, {:array, :string}, null: false, default: "[]"

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:player_builds, [:match_id, :puuid])
    create index(:player_builds, [:puuid, :champion_name])
  end
end
