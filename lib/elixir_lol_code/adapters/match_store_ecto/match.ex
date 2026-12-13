defmodule ElixirLolCode.Adapters.MatchStoreEcto.Match do
  @moduledoc false
  # Adapter-Detail: ein gespeichertes Match inkl. Roh-JSON (Match + Timeline).
  use Ecto.Schema

  @primary_key {:match_id, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  schema "matches" do
    field :platform, :string
    field :queue_id, :integer
    field :patch, :string
    field :started_at, :utc_datetime_usec
    field :ended_at, :utc_datetime_usec
    field :duration_seconds, :integer
    field :raw_match, :map
    field :raw_timeline, :map

    timestamps()
  end
end
