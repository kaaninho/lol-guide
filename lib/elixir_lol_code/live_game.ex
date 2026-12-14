defmodule ElixirLolCode.LiveGame do
  @moduledoc """
  Imperative Shell für die Live-Spiel-Ansicht.

  Ablauf: Riot-ID → PUUID (`Insights.resolve_player/2`, getrackte Spieler ohne
  Riot-Aufruf) → spectator-v5 → parallel league-v4 und Top-Masteries aller
  Teilnehmer (`Task.async_stream`, interaktive Priorität beim Rate-Limiter) →
  gespeicherte Solo/Duo-Spiele aus dem `MatchStore` → `LiveGame.Core.build/1`.

  Fehlerverhalten:
    * Spieler nicht im Spiel (spectator 404) → `{:error, :not_in_game}`
    * Account/Plattform/Spectator-Fehler → `{:error, reason}`
    * einzelne Rang-/Mastery-Abfragen fehlgeschlagen oder Timeout → nur dieser Spieler
      wird markiert, der Rest wird angezeigt.
  """

  require Logger

  alias ElixirLolCode.{Champions, Insights, RateLimiter}
  alias ElixirLolCode.LiveGame.{Core, Game}
  alias ElixirLolCode.Ports.{MatchStore, RiotApi}

  @queue_id 420
  @mastery_count 3
  @concurrency 8
  @lookup_timeout 15_000

  @type reason ::
          :not_in_game | :invalid_riot_id | :invalid_platform | :invalid_game | RiotApi.error()

  @spec fetch(String.t(), String.t()) :: {:ok, Game.t()} | {:error, reason()}
  def fetch(riot_id, platform) do
    api = RiotApi.impl()

    with {:ok, player} <- Insights.resolve_player(riot_id, platform),
         {:ok, raw_game} <- active_game(api, player.puuid, platform) do
      {ranks, masteries} = lookups(api, Core.puuids(raw_game), platform)

      Core.build(%{
        puuid: player.puuid,
        platform: platform,
        raw_game: raw_game,
        ranks: ranks,
        masteries: masteries,
        ids_by_key: Champions.ids_by_key(),
        names: Champions.names(),
        games: MatchStore.impl().player_games(player.puuid, queue_id: @queue_id),
        now: DateTime.utc_now()
      })
    end
  end

  defp active_game(api, puuid, platform) do
    case api.active_game(puuid, platform) do
      {:error, :not_found} -> {:error, :not_in_game}
      other -> other
    end
  end

  # Rang und Masteries aller Teilnehmer parallel; Ergebnis je PUUID {:ok, _} | {:error, _}.
  defp lookups(api, puuids, platform) do
    jobs = for puuid <- puuids, kind <- [:rank, :mastery], do: {kind, puuid}

    results =
      jobs
      |> Task.async_stream(&lookup(api, &1, platform),
        max_concurrency: @concurrency,
        ordered: true,
        timeout: @lookup_timeout,
        on_timeout: :kill_task
      )
      |> Enum.zip(jobs)
      |> Enum.map(fn
        {{:ok, result}, job} -> {job, result}
        {{:exit, reason}, job} -> {job, {:error, {:transport_error, {:exit, reason}}}}
      end)

    Enum.each(results, fn
      {{kind, puuid}, {:error, reason}} ->
        Logger.warning("Live game #{kind} lookup for #{puuid} failed: #{inspect(reason)}")

      _ok ->
        :ok
    end)

    {for({{:rank, puuid}, result} <- results, into: %{}, do: {puuid, result}),
     for({{:mastery, puuid}, result} <- results, into: %{}, do: {puuid, result})}
  end

  defp lookup(api, {kind, puuid}, platform) do
    # Die Seite wartet auf diese Requests → vor Hintergrund-Syncs bedienen.
    RateLimiter.put_priority(:interactive)

    case kind do
      :rank -> api.league_entries_by_puuid(puuid, platform)
      :mastery -> api.champion_masteries_top(puuid, platform, @mastery_count)
    end
  end
end
