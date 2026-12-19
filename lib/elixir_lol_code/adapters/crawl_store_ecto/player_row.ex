defmodule ElixirLolCode.Adapters.CrawlStoreEcto.PlayerRow do
  @moduledoc false
  # Adapter-Detail: ein Spieler aus der Rangliste (Tabelle `crawl_players`).
  use Ecto.Schema

  @primary_key {:puuid, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  @fields [
    :puuid,
    :platform,
    :tier,
    :division,
    :main_role,
    :priority,
    :next_crawl_at,
    :last_crawled_at
  ]

  schema "crawl_players" do
    field :platform, :string
    field :tier, :string
    field :division, :string
    field :main_role, :string
    field :priority, :integer, default: 50
    field :next_crawl_at, :utc_datetime_usec
    field :last_crawled_at, :utc_datetime_usec

    timestamps()
  end

  @doc false
  def fields, do: @fields
end
