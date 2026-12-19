defmodule ElixirLolCode.Adapters.CrawlStoreEcto.MatchRow do
  @moduledoc false
  # Adapter-Detail: ein Spiel in der Warteschlange (Tabelle `crawl_matches`).
  # `id` (autoincrement) hält die Einreihungsreihenfolge.
  use Ecto.Schema

  @timestamps_opts [type: :utc_datetime_usec]

  schema "crawl_matches" do
    field :match_id, :string
    field :region, :string
    field :tier, :string
    field :source_puuid, :string
    field :priority, :integer, default: 50
    field :status, :string, default: "pending"
    field :attempts, :integer, default: 0

    timestamps()
  end
end
