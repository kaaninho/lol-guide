defmodule ElixirLolCode.Adapters.PickSnapshotStoreEcto.SnapshotRow do
  @moduledoc false
  # Adapter-Detail: eine Mitschrift (Tabelle `pick_snapshots`, Listen als JSON-Text).
  use Ecto.Schema

  @timestamps_opts [type: :utc_datetime_usec]

  schema "pick_snapshots" do
    field :puuid, :string
    field :locked_at, :utc_datetime_usec
    field :role, :string
    field :opponent, :string
    field :champion, :string
    field :suggestions, :string, default: "[]"
    field :rank, :integer
    field :score, :float
    field :kind, :string
    field :ban, :string
    field :ban_suggestions, :string, default: "[]"
    field :ban_rank, :integer

    timestamps()
  end
end
