defmodule ElixirLolCode.Adapters.MatchStoreEcto.TrackedPlayerRow do
  @moduledoc false
  # Adapter-Detail: persistierter TrackedPlayer.
  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:puuid, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  @fields [
    :puuid,
    :game_name,
    :tag_line,
    :platform,
    :auto_sync,
    :backfill_target,
    :backfilled_count,
    :backfill_done,
    :last_synced_at
  ]

  schema "tracked_players" do
    field :game_name, :string
    field :tag_line, :string
    field :platform, :string
    field :auto_sync, :boolean, default: false
    field :backfill_target, :integer, default: 1000
    field :backfilled_count, :integer, default: 0
    field :backfill_done, :boolean, default: false
    field :last_synced_at, :utc_datetime_usec

    timestamps()
  end

  @doc "Felder des Domain-Structs (TrackedPlayer) = Spalten dieser Tabelle."
  def fields, do: @fields

  def changeset(row, attrs, allowed \\ @fields) do
    row
    |> cast(attrs, allowed, empty_values: [])
    |> validate_required([:puuid, :platform])
  end
end
