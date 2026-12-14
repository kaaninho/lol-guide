defmodule ElixirLolCode.Ports.LaneStore do
  @moduledoc """
  Port für abgeleitete Lane-Phase-Daten (`LaneDetails.LaneGame`, eine Zeile pro
  `{match_id, puuid}`). Adapter: `ElixirLolCode.Adapters.LaneStoreEcto` (SQLite) und
  `ElixirLolCode.Adapters.LaneStoreMemory` (Tests).

  Übersprungene Spiele (Remake, ohne Timeline/Lane-Gegner) werden ebenfalls vermerkt,
  damit sie nicht bei jedem Seitenaufbau erneut geprüft werden. Speichern ist
  idempotent: Bestehende Einträge werden nicht ersetzt.
  """

  alias ElixirLolCode.LaneDetails.LaneGame

  @doc "Match-IDs, die für den Spieler schon abgeleitet ODER übersprungen wurden."
  @callback derived_match_ids(puuid :: String.t()) :: MapSet.t(String.t())

  @doc "Speichert abgeleitete LaneGames und vermerkt übersprungene Match-IDs eines Spielers."
  @callback store_lane_games(
              puuid :: String.t(),
              lane_games :: [LaneGame.t()],
              skipped_match_ids :: [String.t()]
            ) :: :ok | {:error, term()}

  @doc """
  Abgeleitete LaneGames eines Spielers, nach `ended_at` absteigend (bei Gleichstand
  `match_id` absteigend). Option `champion_name` filtert auf den eigenen Champion.
  """
  @callback lane_games(puuid :: String.t(), opts :: keyword()) :: [LaneGame.t()]

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :lane_store)
end
