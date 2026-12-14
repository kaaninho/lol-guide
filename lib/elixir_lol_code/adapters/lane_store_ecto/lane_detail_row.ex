defmodule ElixirLolCode.Adapters.LaneStoreEcto.LaneDetailRow do
  @moduledoc false
  # Adapter-Detail: ein abgeleitetes LaneGame; Minuten/Tode/Kills als JSON-Listen.
  use Ecto.Schema

  @primary_key false
  @timestamps_opts [type: :utc_datetime_usec]

  schema "lane_details" do
    field :match_id, :string, primary_key: true
    field :puuid, :string, primary_key: true
    field :champion_name, :string
    field :opponent_champion_name, :string
    field :team_position, :string
    field :patch, :string
    field :ended_at, :utc_datetime_usec
    field :win, :boolean, default: false
    field :minutes, {:array, :map}
    field :deaths, {:array, :map}
    field :kills, {:array, :map}

    timestamps()
  end
end

defmodule ElixirLolCode.Adapters.LaneStoreEcto.SkipRow do
  @moduledoc false
  # Adapter-Detail: ein Spiel, das für die Lane-Phase übersprungen wurde.
  use Ecto.Schema

  @primary_key false
  @timestamps_opts [type: :utc_datetime_usec, updated_at: false]

  schema "lane_detail_skips" do
    field :match_id, :string, primary_key: true
    field :puuid, :string, primary_key: true

    timestamps()
  end
end
