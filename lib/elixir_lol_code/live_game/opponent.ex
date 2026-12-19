defmodule ElixirLolCode.LiveGame.Opponent do
  @moduledoc """
  Imperative Shell für den Gegner-Steckbrief im Live-Spiel.

  Ablauf für EINEN Gegner (`LiveGame.Participant` aus `LiveGame.fetch/2`, Rang ist dort
  schon geladen):

    1. parallel: champion-mastery-v4 `by-champion` und match-v5 IDs (Solo/Duo, `count` 20)
    2. bereits gespeicherte Matches aus dem `MatchStore` (`raw_matches/1`) – werden nicht
       erneut geladen
    3. fehlende Matches parallel von Riot (höchstens 20)
    4. `LiveGame.Opponent.Core.build/2`
    5. Stärke des Champions im aktuellen Patch aus den Meta-Daten (`Meta.champion_strength/2`,
       lokal, ohne Riot-Aufruf)

  Also höchstens 22 Riot-Anfragen pro Steckbrief (1 Mastery + 1 ID-Liste + ≤ 20 Matches),
  alle mit interaktiver Priorität beim Rate-Limiter. Neu geladene Matches werden nicht
  gespeichert (ohne Timeline würden sie die Lane-Phase-Analysen getrackter Spieler
  verfälschen, die sie dann nie mehr nachladen).

  Fehlerverhalten: ID-Liste nicht ladbar → `{:error, reason}` (ohne Verlauf kein
  Steckbrief); Mastery-Fehler oder einzelne Matches fehlgeschlagen → Steckbrief trotzdem,
  markiert (`mastery_status: :error`, `missing_games`).
  """

  require Logger

  alias ElixirLolCode.LiveGame.{OpponentProfile, Participant}
  alias ElixirLolCode.LiveGame.Opponent.Core
  alias ElixirLolCode.Meta
  alias ElixirLolCode.Ports.{MatchStore, RiotApi}
  alias ElixirLolCode.Profiles.Core, as: ProfilesCore
  alias ElixirLolCode.RateLimiter

  @concurrency 8
  @timeout 15_000

  @type reason :: :no_puuid | :invalid_platform | RiotApi.error()

  @spec fetch(Participant.t(), String.t()) :: {:ok, OpponentProfile.t()} | {:error, reason()}
  def fetch(%Participant{puuid: puuid} = participant, platform)
      when is_binary(puuid) and puuid != "" do
    api = RiotApi.impl()

    with {:ok, region} <- ProfilesCore.region_for_platform(platform) do
      [mastery, ids] =
        parallel(
          [
            fn -> mastery(api, participant, platform) end,
            fn -> api.match_ids_page(puuid, region, Core.match_ids_page_opts()) end
          ],
          2
        )

      log_mastery_failure(puuid, mastery)

      with {:ok, ids} <- ids do
        stored = MatchStore.impl().raw_matches(Enum.take(ids, Core.recent_games()))
        to_fetch = Core.ids_to_fetch(ids, stored)

        fetched =
          to_fetch
          |> Enum.map(fn id -> fn -> api.match(id, region) end end)
          |> parallel(@concurrency)

        log_match_failures(puuid, Enum.zip(to_fetch, fetched))
        raw_fetched = for {:ok, raw} <- fetched, do: raw

        profile =
          Core.build(participant, %{
            mastery: mastery,
            raw_matches: Map.values(stored) ++ raw_fetched,
            missing_games: length(to_fetch) - length(raw_fetched),
            now: DateTime.utc_now()
          })

        {:ok,
         %{profile | meta: Meta.champion_strength(profile.champion_id, profile.expected_role)}}
      end
    end
  end

  def fetch(_participant, _platform), do: {:error, :no_puuid}

  defp mastery(_api, %Participant{champion_key: nil}, _platform),
    do: {:error, :unknown_champion}

  defp mastery(api, participant, platform),
    do: api.champion_mastery_by_champion(participant.puuid, platform, participant.champion_key)

  # Führt die Funktionen parallel aus (Reihenfolge bleibt); Timeout/Absturz → Fehler-Tupel.
  defp parallel(funs, concurrency) do
    funs
    |> Task.async_stream(
      fn fun ->
        # Die Seite wartet auf diese Requests → vor Hintergrund-Syncs bedienen.
        RateLimiter.put_priority(:interactive)
        fun.()
      end,
      max_concurrency: concurrency,
      ordered: true,
      timeout: @timeout,
      on_timeout: :kill_task
    )
    |> Enum.map(fn
      {:ok, result} -> result
      {:exit, reason} -> {:error, {:transport_error, {:exit, reason}}}
    end)
  end

  defp log_mastery_failure(puuid, {:error, reason}) when reason != :not_found,
    do: Logger.warning("Opponent mastery lookup for #{puuid} failed: #{inspect(reason)}")

  defp log_mastery_failure(_puuid, _mastery), do: :ok

  defp log_match_failures(puuid, fetched) do
    for {id, {:error, reason}} <- fetched do
      Logger.warning("Opponent match #{id} for #{puuid} failed: #{inspect(reason)}")
    end

    :ok
  end
end
