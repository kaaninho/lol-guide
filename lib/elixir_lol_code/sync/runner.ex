defmodule ElixirLolCode.Sync.Runner do
  @moduledoc """
  Imperative Shell: führt EINEN Sync-Lauf für einen Spieler aus (läuft in einem Task
  des `Sync.Worker`). Alle Entscheidungen trifft `ElixirLolCode.Sync.Core`; hier
  passieren nur Port-Aufrufe, Zeit, Logging und Fortschrittsmeldungen.

  Pro neuem Match: Match + Timeline holen (Timeline-Fehler → mit `nil` speichern),
  `Matches.Core.to_player_games/3`, `MatchStore.store_match/4`. Einzelne fehlerhafte
  Matches werden geloggt und übersprungen; `:unauthorized`/`:forbidden` und Fehler beim
  Laden einer ID-Seite brechen den Lauf mit Status `:error` ab.

  Riot-Requests laufen mit Rate-Limiter-Priorität `:background`.

  Am Ende jedes gestarteten Laufs (auch nach nicht-fatalen Fehlern) wird eine Rang-Momentaufnahme
  für den LP-Verlauf gespeichert (`RankHistory.record_from_riot/2`); scheitert das,
  wird es nur geloggt.
  """

  require Logger

  alias ElixirLolCode.Matches.Core, as: MatchesCore
  alias ElixirLolCode.Ports.{MatchStore, RiotApi}
  alias ElixirLolCode.Profiles.Core, as: ProfilesCore
  alias ElixirLolCode.RankHistory
  alias ElixirLolCode.RateLimiter
  alias ElixirLolCode.Sync.{Core, Status}

  @doc """
  Führt einen Lauf aus und liefert den End-Status. `notify` wird mit jedem
  Zwischen-Status aufgerufen. `run_opts` gehen an `Sync.Core.new_run/3`.
  """
  @spec run(String.t(), Status.mode(), (Status.t() -> any()), keyword()) :: Status.t()
  def run(puuid, mode, notify, run_opts \\ []) do
    RateLimiter.put_priority(:background)
    store = MatchStore.impl()

    with %{} = tracked <- store.get_tracked_player(puuid) || {:error, :not_tracked},
         {:ok, region} <- ProfilesCore.region_for_platform(tracked.platform) do
      ctx = %{
        puuid: puuid,
        tracked: tracked,
        region: region,
        store: store,
        api: RiotApi.impl(),
        notify: notify,
        base_total: store.count_player_games(puuid, [])
      }

      run = Core.new_run(mode, tracked, run_opts)
      notify.(Core.running_status(tracked, run, ctx.base_total, now()))
      loop(run, ctx)
    else
      {:error, reason} ->
        Logger.warning("Sync #{puuid} not started: #{inspect(reason)}")
        tracked = store.get_tracked_player(puuid)
        total = store.count_player_games(puuid, [])

        if tracked,
          do: Core.failed_status(tracked, nil, reason, total, now()),
          else: %{Core.idle_status(puuid, nil, total, now()) | state: :error, error: reason}
    end
  end

  defp loop(run, ctx) do
    if Core.done?(run) do
      finish(run, ctx)
    else
      case ctx.api.match_ids_page(ctx.puuid, ctx.region, Core.page_opts(run)) do
        {:ok, page_ids} -> handle_page(run, page_ids, ctx)
        {:error, reason} -> fail(run, reason, ctx)
      end
    end
  end

  defp handle_page(run, page_ids, ctx) do
    new_ids = Core.new_ids(page_ids, ctx.store.stored_match_ids(page_ids))

    case store_matches(run, new_ids, ctx) do
      {:ok, run} ->
        run = Core.after_page(run, page_ids, new_ids)
        update_tracked(ctx, Core.page_changes(run))
        loop(run, ctx)

      {:error, reason, run} ->
        fail(run, reason, ctx)
    end
  end

  defp store_matches(run, ids, ctx) do
    Enum.reduce_while(ids, {:ok, run}, fn id, {:ok, run} ->
      case store_match(id, ctx) do
        :ok ->
          run = Core.record(run, :stored)
          ctx.notify.(Core.running_status(ctx.tracked, run, total(run, ctx), now()))
          {:cont, {:ok, run}}

        {:error, reason} ->
          if Core.fatal?(reason) do
            {:halt, {:error, reason, run}}
          else
            Logger.warning("Sync #{ctx.puuid}: skipping match #{id}: #{inspect(reason)}")
            {:cont, {:ok, Core.record(run, :failed)}}
          end
      end
    end)
  end

  defp store_match(id, ctx) do
    with {:ok, raw_match} <- ctx.api.match(id, ctx.region),
         true <- Core.storable?(raw_match) || {:error, :not_solo_duo},
         {:ok, raw_timeline} <- fetch_timeline(id, ctx),
         {:ok, games} <-
           MatchesCore.to_player_games(raw_match, raw_timeline, ctx.tracked.platform) do
      ctx.store.store_match(id, raw_match, raw_timeline, games)
    end
  rescue
    exception -> {:error, {:exception, Exception.message(exception)}}
  end

  defp fetch_timeline(id, ctx) do
    case ctx.api.timeline(id, ctx.region) do
      {:ok, timeline} ->
        {:ok, timeline}

      {:error, reason} ->
        if Core.fatal?(reason) do
          {:error, reason}
        else
          Logger.info("Sync #{ctx.puuid}: no timeline for #{id}: #{inspect(reason)}")
          {:ok, nil}
        end
    end
  end

  defp finish(run, ctx) do
    record_rank(ctx)
    tracked = update_tracked(ctx, Core.finished_changes(run, now())) || ctx.tracked
    Core.finished_status(tracked, run, count(ctx), now())
  end

  defp fail(run, reason, ctx) do
    Logger.warning("Sync #{ctx.puuid} (#{run.mode}) failed: #{inspect(reason)}")
    if !Core.fatal?(reason), do: record_rank(ctx)
    tracked = update_tracked(ctx, Core.page_changes(run)) || ctx.tracked
    Core.failed_status(tracked, run, reason, count(ctx), now())
  end

  # Best effort: ein Fehler beim Laden der League-Einträge lässt den Lauf nicht scheitern.
  defp record_rank(ctx), do: RankHistory.record_from_riot(ctx.puuid, ctx.tracked.platform)

  defp update_tracked(_ctx, changes) when map_size(changes) == 0, do: nil

  defp update_tracked(ctx, changes) do
    case ctx.store.update_tracked_player(ctx.puuid, changes) do
      {:ok, tracked} -> tracked
      {:error, _} -> nil
    end
  end

  defp total(run, ctx), do: ctx.base_total + run.fetched
  defp count(ctx), do: ctx.store.count_player_games(ctx.puuid, [])

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
