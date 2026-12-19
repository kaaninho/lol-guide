defmodule ElixirLolCode.Adapters.SettingsStoreEcto do
  @moduledoc """
  SQLite-Adapter für `ElixirLolCode.Ports.SettingsStore` (Tabelle `app_settings`,
  Wert als JSON-Text). Nur Übersetzung, keine Logik.
  """
  @behaviour ElixirLolCode.Ports.SettingsStore

  alias ElixirLolCode.Adapters.SettingsStoreEcto.SettingRow
  alias ElixirLolCode.Repo

  @impl true
  def get(key) when is_binary(key) do
    case Repo.get(SettingRow, key) do
      nil -> nil
      %SettingRow{value: json} -> decode(json)
    end
  end

  @impl true
  def put(key, value) when is_binary(key) and is_map(value) do
    now = DateTime.utc_now()

    with {:ok, json} <- Jason.encode(value) do
      Repo.insert_all(
        SettingRow,
        [%{key: key, value: json, inserted_at: now, updated_at: now}],
        on_conflict: {:replace, [:value, :updated_at]},
        conflict_target: [:key]
      )

      :ok
    end
  end

  # Kaputter Inhalt gilt als „nicht gesetzt“ (der Core setzt dann Standardwerte).
  defp decode(json) do
    case Jason.decode(json) do
      {:ok, value} when is_map(value) -> value
      _ -> nil
    end
  end
end
