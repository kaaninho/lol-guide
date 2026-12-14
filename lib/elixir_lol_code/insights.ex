defmodule ElixirLolCode.Insights do
  @moduledoc """
  Imperative Shell für Erkenntnisse aus der gespeicherten Solo/Duo-Historie.

  Holt Spiele über den `MatchStore`-Port und übergibt sie an `Insights.Core`.
  Datenentscheidungen trifft der Core; hier wird nur orchestriert.
  """

  alias ElixirLolCode.Champions
  alias ElixirLolCode.Insights.{Core, Report, Row}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Ports.{MatchStore, RiotApi}
  alias ElixirLolCode.Profiles.Core, as: ProfilesCore

  @queue_id 420

  @type player :: %{
          puuid: String.t(),
          game_name: String.t(),
          tag_line: String.t(),
          platform: String.t()
        }

  @doc """
  Riot-ID + Plattform → PUUID und Anzeigename. Bekannte (getrackte) Spieler kommen
  aus dem `MatchStore`, nur unbekannte kosten einen Riot-Aufruf (account-v1).
  """
  @spec resolve_player(String.t(), String.t()) ::
          {:ok, player()}
          | {:error, :invalid_riot_id | :invalid_platform | :invalid_account | RiotApi.error()}
  def resolve_player(riot_id, platform) do
    with {:ok, {game_name, tag_line}} <- ProfilesCore.parse_riot_id(riot_id),
         {:ok, region} <- ProfilesCore.region_for_platform(platform) do
      case MatchStore.impl().find_tracked_player(game_name, tag_line, platform) do
        %TrackedPlayer{} = tracked ->
          {:ok, Map.take(tracked, [:puuid, :game_name, :tag_line, :platform])}

        nil ->
          resolve_via_riot(game_name, tag_line, region, platform)
      end
    end
  end

  defp resolve_via_riot(game_name, tag_line, region, platform) do
    with {:ok, raw_account} <- RiotApi.impl().account_by_riot_id(game_name, tag_line, region),
         {:ok, account} <- ProfilesCore.to_account(raw_account, {game_name, tag_line}) do
      {:ok, Map.put(account, :platform, platform)}
    end
  end

  @doc "Alle Auswertungen (Optionen siehe `Insights.Core`, z. B. `utc_offset_minutes`)."
  @spec report(String.t(), keyword()) :: Report.t()
  def report(puuid, opts \\ []), do: puuid |> games() |> Core.report(with_names(opts))

  @doc "Pick-Helfer gegen einen Lane-Gegner (Option `team_position`)."
  @spec pick_suggestions(String.t(), String.t(), keyword()) :: [Row.t()]
  def pick_suggestions(puuid, enemy_champion, opts \\ []) do
    puuid |> games() |> Core.pick_suggestions(enemy_champion, with_names(opts))
  end

  @doc "Alle Lane-Gegner-Champions aus den Matchups, alphabetisch (für eine Auswahl)."
  @spec enemy_champions(String.t()) :: [String.t()]
  def enemy_champions(puuid) do
    puuid |> games() |> Core.enemy_champions()
  end

  defp games(puuid), do: MatchStore.impl().player_games(puuid, queue_id: @queue_id)

  # Anzeigenamen der Champions für Labels (Data Dragon, gecacht), wenn nicht übergeben.
  defp with_names(opts), do: Keyword.put_new_lazy(opts, :champion_names, &Champions.names/0)
end
