defmodule ElixirLolCode.Repo.Migrations.CreateLaneDetails do
  use Ecto.Migration

  def change do
    create table(:lane_details, primary_key: false) do
      add :match_id, :string, primary_key: true
      add :puuid, :string, primary_key: true
      add :champion_name, :string, null: false
      add :opponent_champion_name, :string, null: false
      add :team_position, :string
      add :patch, :string
      add :ended_at, :utc_datetime_usec
      add :win, :boolean, null: false, default: false
      # JSON-Listen (Minute 1..15 bzw. Tode/Kills vor 15:00)
      add :minutes, :text, null: false
      add :deaths, :text, null: false
      add :kills, :text, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create index(:lane_details, [:puuid, :champion_name])

    create table(:lane_detail_skips, primary_key: false) do
      add :match_id, :string, primary_key: true
      add :puuid, :string, primary_key: true

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end
  end
end
