defmodule ElixirLolCode.Repo.Migrations.CreateGoals do
  use Ecto.Migration

  def change do
    create table(:goals) do
      add :puuid, :string, null: false
      add :kind, :string, null: false
      add :target, :float, null: false
      add :champion_name, :string
      add :role, :string
      add :archived, :boolean, null: false, default: false
      add :retroactive, :boolean, null: false, default: false
      add :created_at, :utc_datetime_usec, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create index(:goals, [:puuid])
  end
end
