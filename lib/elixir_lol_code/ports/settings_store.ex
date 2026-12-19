defmodule ElixirLolCode.Ports.SettingsStore do
  @moduledoc """
  Port für App-Einstellungen als Schlüssel → JSON-Map (Tabelle `app_settings`).
  Adapter: `ElixirLolCode.Adapters.SettingsStoreEcto` (SQLite) und
  `ElixirLolCode.Adapters.SettingsStoreMemory` (Tests).

  Der Adapter speichert nur; Standardwerte und Validierung liegen im Core
  (z. B. `ElixirLolCode.Settings.LogCore.from_stored/1`).
  """

  @doc "Gespeicherter Wert (JSON-Map mit String-Schlüsseln) oder `nil`."
  @callback get(key :: String.t()) :: map() | nil

  @doc "Wert speichern (ersetzt einen vorhandenen)."
  @callback put(key :: String.t(), value :: map()) :: :ok | {:error, term()}

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :settings_store)
end
