defmodule ElixirLolCode.Adapters.SettingsStoreEcto.SettingRow do
  @moduledoc false
  # Adapter-Detail: eine Einstellung als JSON-Text (Tabelle `app_settings`).
  use Ecto.Schema

  @primary_key {:key, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  schema "app_settings" do
    field :value, :string

    timestamps()
  end
end
