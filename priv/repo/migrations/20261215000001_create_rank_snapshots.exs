defmodule ElixirLolCode.Repo.Migrations.CreateRankSnapshots do
  use Ecto.Migration

  def change do
    create table(:rank_snapshots) do
      add :puuid, :string, null: false
      add :queue, :string, null: false
      add :tier, :string, null: false
      add :rank, :string
      add :league_points, :integer, null: false, default: 0
      add :wins, :integer, null: false, default: 0
      add :losses, :integer, null: false, default: 0
      add :recorded_at, :utc_datetime_usec, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:rank_snapshots, [:puuid, :queue, :recorded_at])
  end
end
