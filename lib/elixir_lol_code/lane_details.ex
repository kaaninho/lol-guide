defmodule ElixirLolCode.LaneDetails do
  @moduledoc """
  Imperative Shell für die Lane-Phase im Detail.

  Leitet fehlende `LaneGame`s lazy ab: Match-IDs aus `MatchStore.player_games/2` minus
  der schon abgeleiteten/übersprungenen (`LaneStore`), Timelines in Batches
  (≤ 25 Matches) aus dem `MatchStore`, Ableitung in `LaneDetails.Core`, Speichern im
  `LaneStore`. Die Auswertung selbst ist rein (`LaneDetails.Core`).
  """

  alias ElixirLolCode.{Champions, Insights}
  alias ElixirLolCode.LaneDetails.{Analysis, Core, LaneGame}
  alias ElixirLolCode.Ports.{LaneStore, MatchStore}

  @queue_id 420
  @batch_size 25

  @doc "Riot-ID + Plattform → Spieler (wie `Insights.resolve_player/2`)."
  defdelegate resolve_player(riot_id, platform), to: Insights

  @doc """
  Leitet alle noch fehlenden Spiele des Spielers ab. Option `on_progress`:
  `fn done, total -> … end`, aufgerufen vor dem ersten und nach jedem Batch
  (nur, wenn es etwas abzuleiten gibt).
  """
  @spec derive_missing(String.t(), keyword()) ::
          {:ok, %{derived: non_neg_integer(), skipped: non_neg_integer()}} | {:error, term()}
  def derive_missing(puuid, opts \\ []) do
    on_progress = Keyword.get(opts, :on_progress, fn _done, _total -> :ok end)
    derived = LaneStore.impl().derived_match_ids(puuid)

    pending =
      puuid
      |> MatchStore.impl().player_games(queue_id: @queue_id)
      |> Enum.reject(&MapSet.member?(derived, &1.match_id))

    total = length(pending)
    if total > 0, do: on_progress.(0, total)

    pending
    |> Enum.chunk_every(@batch_size)
    |> Enum.reduce_while({:ok, %{derived: 0, skipped: 0}, 0}, fn batch, {:ok, acc, done} ->
      case derive_batch(puuid, batch) do
        {:ok, {lane_games, skipped}} ->
          done = done + length(batch)
          on_progress.(done, total)

          acc = %{
            derived: acc.derived + length(lane_games),
            skipped: acc.skipped + length(skipped)
          }

          {:cont, {:ok, acc, done}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, counts, _done} -> {:ok, counts}
      {:error, _} = error -> error
    end
  end

  defp derive_batch(puuid, games) do
    timelines =
      games
      |> Enum.filter(&Core.derivable?/1)
      |> Enum.map(& &1.match_id)
      |> MatchStore.impl().raw_timelines()

    {lane_games, skipped} =
      Enum.reduce(games, {[], []}, fn game, {lane_games, skipped} ->
        case Core.derive(game, Map.get(timelines, game.match_id)) do
          {:ok, lane_game} -> {[lane_game | lane_games], skipped}
          {:skip, _reason} -> {lane_games, [game.match_id | skipped]}
        end
      end)

    case LaneStore.impl().store_lane_games(puuid, lane_games, skipped) do
      :ok -> {:ok, {lane_games, skipped}}
      {:error, _} = error -> error
    end
  end

  @doc "Alle abgeleiteten Spiele des Spielers (neueste zuerst)."
  @spec lane_games(String.t()) :: [LaneGame.t()]
  def lane_games(puuid), do: LaneStore.impl().lane_games(puuid, [])

  @doc "Champion-Anzeigenamen (Data Dragon, gecacht)."
  @spec champion_names() :: map()
  def champion_names, do: Champions.names()

  @doc "Eigene Champions für die Auswahl (siehe `Core.champions/2`)."
  defdelegate champions(lane_games, names), to: Core

  @doc "Lane-Gegner eines eigenen Champions (siehe `Core.opponents/3`)."
  defdelegate opponents(lane_games, champion, names), to: Core

  @doc "Auswertung einer Auswahl (siehe `Core.analyze/2`)."
  @spec analyze([LaneGame.t()], keyword()) :: Analysis.t()
  def analyze(lane_games, opts), do: Core.analyze(lane_games, opts)
end
