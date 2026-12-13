defmodule ElixirLolCode.Repo.Migrations.CreateMatches do
  use Ecto.Migration

  def change do
    create table(:matches, primary_key: false) do
      add :match_id, :string, primary_key: true
      add :platform, :string
      add :queue_id, :integer
      add :patch, :string
      add :started_at, :utc_datetime_usec
      add :ended_at, :utc_datetime_usec
      add :duration_seconds, :integer
      add :raw_match, :map, null: false
      add :raw_timeline, :map

      timestamps(type: :utc_datetime_usec)
    end
  end
end
