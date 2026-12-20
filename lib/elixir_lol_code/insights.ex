defmodule ElixirLolCode.Insights do
  @moduledoc """
  Imperative Shell für Erkenntnisse aus der gespeicherten Solo/Duo-Historie.

  Holt Spiele über den `MatchStore`-Port und übergibt sie an `Insights.Core`.
  Datenentscheidungen trifft der Core; hier wird nur orchestriert.
  """

  alias ElixirLolCode.Champions
  alias ElixirLolCode.Insights.{Core, Filter, LearningCurve, Report, Row, Summary}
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

  @doc "Lane-Gegner bereits geladener Spiele, häufigste zuerst (siehe `Core.frequent_enemies/1`)."
  @spec frequent_enemies(Core.games()) :: [String.t()]
  defdelegate frequent_enemies(games), to: Core

  @doc "Alle Lane-Gegner-Champions aus den Matchups, alphabetisch (für eine Auswahl)."
  @spec enemy_champions(String.t()) :: [String.t()]
  def enemy_champions(puuid) do
    puuid |> games() |> Core.enemy_champions()
  end

  @doc """
  Gespeicherte Solo/Duo-Spiele eines Spielers. Für Seiten, die mehrfach mit wechselnden Filtern
  auswerten (`report_for/3`), ohne jedes Mal neu aus dem Store zu laden.
  """
  @spec player_games(String.t()) :: Core.games()
  def player_games(puuid), do: games(puuid)

  @doc "Auswertung bereits geladener Spiele nach globalen Filtern (Champion, Rolle, Zeitraum)."
  @spec report_for(Core.games(), Filter.t(), keyword()) :: Report.t()
  def report_for(games, %Filter{} = filter, opts \\ []) do
    games |> Filter.filter_games(filter, DateTime.utc_now()) |> Core.report(with_names(opts))
  end

  @doc """
  Lernkurve pro Champion (siehe `Insights.LearningCurve`): nummeriert über die ganze Historie,
  ausgewertet für die nach den globalen Filtern ausgewählten Spiele.
  """
  @spec learning_curve(Core.games(), Filter.t(), keyword()) :: LearningCurve.t()
  def learning_curve(games, %Filter{} = filter, opts \\ []) do
    selection = Filter.filter_games(games, filter, DateTime.utc_now())
    LearningCurve.build(games, selection, with_names(opts))
  end

  @doc "Kurzfazit der Lernkurve für den Überblick."
  @spec learning_curve_summary(LearningCurve.t()) :: LearningCurve.line()
  defdelegate learning_curve_summary(curve), to: LearningCurve, as: :summary

  @doc "Sichtbare Champions der Lernkurve nach Mindestspielen und Suche."
  @spec visible_learning_curves([LearningCurve.Champion.t()], Filter.t()) ::
          {[LearningCurve.Champion.t()], non_neg_integer()}
  defdelegate visible_learning_curves(champions, filter), to: LearningCurve, as: :visible

  @doc "Kurzfazit je Bereich (siehe `Insights.Summary`)."
  @spec summary(Report.t(), keyword()) :: Summary.t()
  defdelegate summary(report, opts \\ []), to: Summary, as: :build

  @doc "URL-Query → globale Filter (siehe `Insights.Filter`)."
  @spec parse_filter(map()) :: Filter.t()
  defdelegate parse_filter(params), to: Filter, as: :from_params

  @doc "Globale Filter → URL-Query."
  @spec filter_params(Filter.t()) :: map()
  defdelegate filter_params(filter), to: Filter, as: :to_params

  @doc "Sichtbare Zeilen einer Tabelle und Anzahl ausgeblendeter (siehe `Insights.Filter`)."
  @spec visible_rows([Row.t()], Filter.t(), keyword()) :: {[Row.t()], non_neg_integer()}
  defdelegate visible_rows(rows, filter, opts \\ []), to: Filter

  @doc "Teil der Filter, der die Auswertung ändert (Cache-Schlüssel, siehe `Insights.Filter`)."
  @spec filter_games_key(Filter.t()) :: term()
  defdelegate filter_games_key(filter), to: Filter, as: :games_key

  @doc "Erlaubte Werte für die Mindestanzahl Spiele."
  @spec min_games_options() :: [pos_integer()]
  defdelegate min_games_options(), to: Filter

  @doc "Eigene Champions der Spiele (für den Champion-Filter)."
  @spec own_champions(Core.games()) :: [String.t()]
  defdelegate own_champions(games), to: Filter

  defp games(puuid), do: MatchStore.impl().player_games(puuid, queue_id: @queue_id)

  # Anzeigenamen der Champions für Labels (Data Dragon, gecacht), wenn nicht übergeben.
  defp with_names(opts), do: Keyword.put_new_lazy(opts, :champion_names, &Champions.names/0)
end
