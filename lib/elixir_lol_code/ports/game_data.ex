defmodule ElixirLolCode.Ports.GameData do
  @moduledoc """
  Port zu statischen Spieldaten (Data Dragon). Adapter liefern rohe, dekodierte
  JSON-Maps (String-Keys) und kennen keine Domänenlogik.
  """

  @type error :: :not_found | {:http_error, non_neg_integer()} | {:transport_error, term()}

  @doc "Rohes `champion.json` (deutsche Namen) für eine Data-Dragon-Version wie \"16.24.1\"."
  @callback champions(version :: String.t()) :: {:ok, map()} | {:error, error()}

  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :game_data)
end
