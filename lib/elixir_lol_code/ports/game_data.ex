defmodule ElixirLolCode.Ports.GameData do
  @moduledoc """
  Port zu statischen Spieldaten (Data Dragon). Adapter liefern rohe, dekodierte
  JSON-Maps (String-Keys) und kennen keine Domänenlogik.
  """

  @type error :: :not_found | {:http_error, non_neg_integer()} | {:transport_error, term()}

  @doc "Rohes `champion.json` (deutsche Namen) für eine Data-Dragon-Version wie \"16.24.1\"."
  @callback champions(version :: String.t()) :: {:ok, map()} | {:error, error()}

  @doc "Rohes `item.json` (deutsche Namen, Gold, `into`, Tags) für eine Data-Dragon-Version."
  @callback items(version :: String.t()) :: {:ok, map()} | {:error, error()}

  @doc "Rohes `runesReforged.json` (deutsch): Liste der Runenbäume mit ihren Runen."
  @callback runes(version :: String.t()) :: {:ok, [map()]} | {:error, error()}

  @doc "Rohes `summoner.json` (deutsche Beschwörerzauber) für eine Data-Dragon-Version."
  @callback summoner_spells(version :: String.t()) :: {:ok, map()} | {:error, error()}

  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :game_data)
end
