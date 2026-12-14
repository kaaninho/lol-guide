defmodule ElixirLolCode.Adapters.RankHistoryStoreEcto.SnapshotRow do
  @moduledoc false
  # Adapter-Detail: persistierte Rang-Momentaufnahme.
  use Ecto.Schema

  @timestamps_opts [type: :utc_datetime_usec, updated_at: false]

  schema "rank_snapshots" do
    field :puuid, :string
    field :queue, :string
    field :tier, :string
    field :rank, :string
    field :league_points, :integer, default: 0
    field :wins, :integer, default: 0
    field :losses, :integer, default: 0
    field :recorded_at, :utc_datetime_usec

    timestamps()
  end
end
