defmodule ElixirLolCode.Ports.RiotApi do
  @moduledoc """
  Port zur Riot-API. Adapter liefern rohe, dekodierte JSON-Maps (String-Keys)
  und kennen keine Domänenlogik.

  `region` ist eine Routing-Region ("europe", "americas", "asia", "sea"),
  `platform` ein Plattform-Host ("euw1", "eun1", "na1", "kr", ...).
  """

  @type error ::
          :not_found
          | :unauthorized
          | :forbidden
          | :rate_limited
          | {:http_error, non_neg_integer()}
          | {:transport_error, term()}

  @type result(t) :: {:ok, t} | {:error, error()}

  @callback account_by_riot_id(
              game_name :: String.t(),
              tag_line :: String.t(),
              region :: String.t()
            ) ::
              result(map())

  @callback summoner_by_puuid(puuid :: String.t(), platform :: String.t()) :: result(map())

  @callback league_entries_by_puuid(puuid :: String.t(), platform :: String.t()) ::
              result([map()])

  @callback match_ids_by_puuid(puuid :: String.t(), region :: String.t(), count :: pos_integer()) ::
              result([String.t()])

  @callback match(match_id :: String.t(), region :: String.t()) :: result(map())

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :riot_api)
end
