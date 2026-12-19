defmodule ElixirLolCode.Deaths do
  @moduledoc """
  Imperative Shell der Todes-Analyse (Core: `Deaths.Core`).

  Timelines sind groß (Roh-JSON, je Spiel mehrere 100 KB); sie bei jedem Seitenaufruf neu zu
  lesen, würde bei ~800 Spielen viele Sekunden dauern. Darum werden die Tode einmalig
  abgeleitet und im `DeathStore` gespeichert (wie `LaneDetails`): beim ersten Aufruf alle
  fehlenden Spiele in Batches (≤ 25 Timelines aus dem `MatchStore`), danach nur neue.
  Die Einteilung (Phase, Bereich, Situation) und die Auswertung rechnet der Core beim Lesen.
  **Keine Riot-Anfragen.**
  """

  alias ElixirLolCode.Deaths.{Analysis, Core, GameDeaths}
  alias ElixirLolCode.Insights.Filter
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Ports.{DeathStore, MatchStore}

  @queue_id 420
  @batch_size 25

  @doc """
  Leitet alle noch fehlenden Spiele des Spielers ab und speichert sie. `games`: die
  gespeicherten Spiele (z. B. aus `Insights.player_games/1`), sonst aus dem `MatchStore`.
  """
  @spec derive_missing(String.t(), [PlayerGame.t()] | nil) ::
          {:ok, %{derived: non_neg_integer(), skipped: non_neg_integer()}} | {:error, term()}
  def derive_missing(puuid, games \\ nil) do
    processed = DeathStore.impl().processed_match_ids(puuid)

    (games || MatchStore.impl().player_games(puuid, queue_id: @queue_id))
    |> Enum.reject(&MapSet.member?(processed, &1.match_id))
    |> Enum.chunk_every(@batch_size)
    |> Enum.reduce_while({:ok, %{derived: 0, skipped: 0}}, fn batch, {:ok, acc} ->
      case derive_batch(puuid, batch) do
        {:ok, {derived, skipped}} ->
          {:cont,
           {:ok,
            %{derived: acc.derived + length(derived), skipped: acc.skipped + length(skipped)}}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
  end

  defp derive_batch(puuid, games) do
    timelines =
      games
      |> Enum.filter(&Core.derivable?/1)
      |> Enum.map(& &1.match_id)
      |> MatchStore.impl().raw_timelines()

    {derived, skipped} = derive_games(games, timelines)

    case DeathStore.impl().store_game_deaths(puuid, derived, skipped) do
      :ok -> {:ok, {derived, skipped}}
      {:error, _} = error -> error
    end
  end

  defp derive_games(games, timelines) do
    Enum.reduce(games, {[], []}, fn game, {derived, skipped} ->
      case Core.derive(game, Map.get(timelines, game.match_id)) do
        {:ok, game_deaths} -> {[game_deaths | derived], skipped}
        {:skip, _reason} -> {derived, [game.match_id | skipped]}
      end
    end)
  end

  @doc """
  Leitet Fehlendes ab und liefert alle abgeleiteten Spiele als `%{match_id => GameDeaths}`.
  Ableitungsfehler beim Speichern → `{:error, reason}`.
  """
  @spec load(String.t(), [PlayerGame.t()] | nil) ::
          {:ok, %{optional(String.t()) => GameDeaths.t()}} | {:error, term()}
  def load(puuid, games \\ nil) do
    with {:ok, _counts} <- derive_missing(puuid, games) do
      {:ok, puuid |> DeathStore.impl().game_deaths([]) |> Map.new(&{&1.match_id, &1})}
    end
  end

  @doc """
  Auswertung bereits geladener Spiele und Tode nach den globalen Filtern der
  Erkenntnis-Seite (Champion, Rolle, Zeitraum; siehe `Insights.Filter`).
  """
  @spec analyze([PlayerGame.t()], %{optional(String.t()) => GameDeaths.t()}, Filter.t()) ::
          Analysis.t()
  def analyze(games, game_deaths, %Filter{} = filter) do
    games
    |> Filter.filter_games(filter, DateTime.utc_now())
    |> Core.analyze(game_deaths)
  end

  @doc """
  Klassifizierte Tode eines gespeicherten Spiels (für die Spielauswertung). Noch nicht
  abgeleitet → einmalig aus der gespeicherten Timeline ableiten und speichern.
  `{:error, :no_timeline}` bei Remakes und Spielen ohne brauchbare Timeline.
  """
  @spec game(String.t(), String.t()) ::
          {:ok, [Core.classified()]} | {:error, :not_found | :no_timeline}
  def game(puuid, match_id) do
    store = DeathStore.impl()

    case store.game_deaths(puuid, match_ids: [match_id]) do
      [%GameDeaths{} = game_deaths] -> {:ok, Core.game_view(game_deaths)}
      [] -> derive_one(puuid, match_id)
    end
  end

  defp derive_one(puuid, match_id) do
    games = MatchStore.impl().player_games(puuid, queue_id: @queue_id)

    case Enum.find(games, &(&1.match_id == match_id)) do
      nil ->
        {:error, :not_found}

      game ->
        timeline = Map.get(MatchStore.impl().raw_timelines([match_id]), match_id)

        case Core.derive(game, timeline) do
          {:ok, game_deaths} ->
            _ = DeathStore.impl().store_game_deaths(puuid, [game_deaths], [])
            {:ok, Core.game_view(game_deaths)}

          {:skip, _reason} ->
            {:error, :no_timeline}
        end
    end
  end

  @doc "Kartengröße (Riot-Koordinaten) für Darstellungen."
  @spec map_max() :: pos_integer()
  defdelegate map_max(), to: Core

  @doc "Anzeigename eines Kartenbereichs."
  @spec area_label(Core.area()) :: String.t()
  defdelegate area_label(area), to: Core

  @doc "Anzeigename einer Situation."
  @spec situation_label(Core.situation()) :: String.t()
  defdelegate situation_label(situation), to: Core
end
