defmodule ElixirLolCode.Adapters.CrawlStoreEcto.StateRow do
  @moduledoc false
  # Adapter-Detail: ein Zustandswert als JSON-Text (Tabelle `crawl_state`).
  use Ecto.Schema

  @primary_key {:key, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  schema "crawl_state" do
    field :value, :string

    timestamps()
  end
end
