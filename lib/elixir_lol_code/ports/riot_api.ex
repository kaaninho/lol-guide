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

  @doc """
  league-v4 Einträge einer Liga-Stufe (Solo/Duo), seitenweise:
  `/lol/league/v4/entries/RANKED_SOLO_5x5/{tier}/{division}?page={page}` (Plattform).
  `tier` z. B. `"SILVER"`, `division` `"I"`..`"IV"`, `page` ab 1. Hinter der letzten
  Seite liefert Riot eine leere Liste. Einträge u. a. mit `puuid`, `tier`, `rank`,
  `leaguePoints`, `wins`, `losses`, `inactive`.
  """
  @callback league_entries_by_tier(
              platform :: String.t(),
              tier :: String.t(),
              division :: String.t(),
              page :: pos_integer()
            ) :: result([map()])

  @callback match_ids_by_puuid(puuid :: String.t(), region :: String.t(), count :: pos_integer()) ::
              result([String.t()])

  @callback match(match_id :: String.t(), region :: String.t()) :: result(map())

  @typedoc """
  Seiten-Abfrage für match-v5 ids. `count` 1..100, `queue` z. B. 420 (Solo/Duo),
  `start_time` Epoch-Sekunden (nur Matches danach). nil-Werte werden nicht gesendet.
  """
  @type page_opts :: %{
          start: non_neg_integer(),
          count: 1..100,
          queue: integer() | nil,
          start_time: integer() | nil
        }

  @callback match_ids_page(puuid :: String.t(), region :: String.t(), page_opts()) ::
              result([String.t()])

  @doc "match-v5 Timeline: `/lol/match/v5/matches/{matchId}/timeline` (regional)."
  @callback timeline(match_id :: String.t(), region :: String.t()) :: result(map())

  @doc """
  spectator-v5 laufendes Spiel: `/lol/spectator/v5/active-games/by-summoner/{puuid}`
  (Plattform). Ist der Spieler gerade nicht im Spiel, liefert Riot 404 → `{:error, :not_found}`.
  """
  @callback active_game(puuid :: String.t(), platform :: String.t()) :: result(map())

  @doc """
  champion-mastery-v4 Top-Champions:
  `/lol/champion-mastery/v4/champion-masteries/by-puuid/{puuid}/top?count=` (Plattform).
  """
  @callback champion_masteries_top(
              puuid :: String.t(),
              platform :: String.t(),
              count :: pos_integer()
            ) :: result([map()])

  @doc """
  champion-mastery-v4 für genau einen Champion:
  `/lol/champion-mastery/v4/champion-masteries/by-puuid/{puuid}/by-champion/{championId}`
  (Plattform). Hat der Spieler den Champion nie gespielt, liefert Riot 404 → `{:error, :not_found}`.
  """
  @callback champion_mastery_by_champion(
              puuid :: String.t(),
              platform :: String.t(),
              champion_key :: integer()
            ) :: result(map())

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :riot_api)
end
