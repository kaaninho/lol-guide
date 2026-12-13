defmodule ElixirLolCode.Repo.Migrations.CreateTrackedPlayers do
  use Ecto.Migration

  def change do
    create table(:tracked_players, primary_key: false) do
      add :puuid, :string, primary_key: true
      add :game_name, :string
      add :tag_line, :string
      add :platform, :string, null: false
      add :auto_sync, :boolean, null: false, default: false
      add :backfill_target, :integer, null: false, default: 1000
      add :backfilled_count, :integer, null: false, default: 0
      add :backfill_done, :boolean, null: false, default: false
      add :last_synced_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create index(:tracked_players, [:auto_sync])
  end
end
