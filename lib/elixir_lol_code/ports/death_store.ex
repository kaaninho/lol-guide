defmodule ElixirLolCode.Ports.DeathStore do
  @moduledoc """
  Port für abgeleitete Todes-Daten (`Deaths.GameDeaths`, eine Zeile pro Tod plus ein
  Vermerk pro `{match_id, puuid}`). Adapter: `ElixirLolCode.Adapters.DeathStoreEcto`
  (SQLite) und `ElixirLolCode.Adapters.DeathStoreMemory` (Tests).

  Jedes bearbeitete Spiel wird vermerkt – auch ohne Tod und übersprungene (Remake, ohne
  Timeline) –, damit nichts bei jedem Seitenaufruf erneut aus der Timeline gelesen wird.
  Speichern ist idempotent: Bestehende Einträge werden nicht ersetzt.
  """

  alias ElixirLolCode.Deaths.GameDeaths

  @doc "Match-IDs, die für den Spieler schon abgeleitet ODER übersprungen wurden."
  @callback processed_match_ids(puuid :: String.t()) :: MapSet.t(String.t())

  @doc "Speichert abgeleitete Spiele (mit ihren Toden) und vermerkt übersprungene Match-IDs."
  @callback store_game_deaths(
              puuid :: String.t(),
              game_deaths :: [GameDeaths.t()],
              skipped_match_ids :: [String.t()]
            ) :: :ok | {:error, term()}

  @doc """
  Abgeleitete Spiele eines Spielers (ohne übersprungene), nach `match_id` absteigend,
  Tode je Spiel nach Zeit. Option `match_ids` schränkt auf diese Spiele ein.
  """
  @callback game_deaths(puuid :: String.t(), opts :: keyword()) :: [GameDeaths.t()]

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :death_store)
end
