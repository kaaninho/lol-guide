defmodule ElixirLolCode.Repo.Migrations.CreatePlayerGames do
  use Ecto.Migration

  def change do
    create table(:player_games) do
      add :match_id,
          references(:matches, column: :match_id, type: :string, on_delete: :delete_all),
          null: false

      add :puuid, :string, null: false
      # Position im Teilnehmer-Array des Matches (stabile Reihenfolge für allies/enemies).
      add :slot, :integer, null: false, default: 0
      add :game_name, :string
      add :tag_line, :string
      add :platform, :string
      add :queue_id, :integer
      add :patch, :string
      add :started_at, :utc_datetime_usec
      add :ended_at, :utc_datetime_usec
      add :duration_seconds, :integer
      add :team_id, :integer
      add :team_position, :string
      add :champion_name, :string
      add :win, :boolean
      add :kills, :integer
      add :deaths, :integer
      add :assists, :integer
      add :cs, :integer
      add :gold, :integer
      add :champion_damage, :integer
      add :damage_share, :float
      add :kill_participation, :float
      add :vision_score, :integer
      add :opponent_puuid, :string
      add :opponent_champion_name, :string
      add :gold_diff_at_10, :integer
      add :gold_diff_at_15, :integer
      add :cs_diff_at_10, :integer
      add :cs_diff_at_15, :integer
      add :xp_diff_at_10, :integer
      add :xp_diff_at_15, :integer
      add :deaths_before_15, :integer
      add :remake, :boolean, null: false, default: false
      add :first_blood, :boolean, null: false, default: false
      add :dragon_takedowns, :integer, null: false, default: 0
      add :baron_takedowns, :integer, null: false, default: 0
      add :herald_takedowns, :integer, null: false, default: 0
      add :turret_takedowns, :integer, null: false, default: 0

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:player_games, [:match_id, :puuid])
    create index(:player_games, [:puuid, :queue_id, :ended_at])
  end
end
