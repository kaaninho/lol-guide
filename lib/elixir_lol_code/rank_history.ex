defmodule ElixirLolCode.RankHistory do
  @moduledoc """
  Imperative Shell für den LP-/Rangverlauf.

  Riot liefert keine historischen LP, deshalb wird bei jedem Laden der Profilseite
  (`Profiles.fetch_profile/2`) und am Ende jedes Sync-Laufs eine Momentaufnahme je
  Ranked-Queue (Solo/Duo, Flex) gespeichert – aber nur, wenn sie sich laut
  `RankHistory.Core.changed?/2` von der letzten unterscheidet.

  Aufzeichnen ist best effort: Fehler werden geloggt und nie an den Aufrufer
  weitergereicht, damit Profil und Sync davon unberührt bleiben.
  """

  require Logger

  alias ElixirLolCode.Ports.{MatchStore, RankHistoryStore, RiotApi}
  alias ElixirLolCode.Profiles.Core, as: ProfilesCore
  alias ElixirLolCode.Profiles.RankedEntry
  alias ElixirLolCode.RankHistory.{Chart, Core, Snapshot}

  @doc "Speichert geänderte Aufnahmen aus bereits geladenen Ranglisten-Einträgen."
  @spec record_entries(String.t(), [RankedEntry.t()], DateTime.t()) :: :ok
  def record_entries(puuid, entries, recorded_at \\ DateTime.utc_now()) do
    store = RankHistoryStore.impl()

    entries
    |> Core.snapshots(puuid, recorded_at)
    |> Enum.each(fn snapshot ->
      if Core.changed?(store.latest_snapshot(puuid, snapshot.queue), snapshot) do
        case store.record_snapshot(snapshot) do
          :ok -> :ok
          {:error, reason} -> log_failure(puuid, reason)
        end
      end
    end)
  rescue
    exception -> log_failure(puuid, {:exception, Exception.message(exception)})
  end

  @doc """
  Lädt die League-Einträge über den Riot-Port und zeichnet sie auf (für den Sync; die
  Rate-Limiter-Priorität des aufrufenden Prozesses gilt). Liefert nie einen Fehler
  nach außen, nur `{:error, reason}` als Information.
  """
  @spec record_from_riot(String.t(), String.t()) :: :ok | {:error, term()}
  def record_from_riot(puuid, platform) do
    case RiotApi.impl().league_entries_by_puuid(puuid, platform) do
      {:ok, raw_entries} ->
        record_entries(puuid, ProfilesCore.to_ranked_entries(raw_entries))

      {:error, reason} ->
        log_failure(puuid, reason)
        {:error, reason}
    end
  rescue
    exception ->
      reason = {:exception, Exception.message(exception)}
      log_failure(puuid, reason)
      {:error, reason}
  end

  @doc "Chart-Modell einer Queue (Aufnahmen + gespeicherte Spiele im Zeitraum für Marker)."
  @spec chart(String.t(), Snapshot.queue()) :: Chart.t()
  def chart(puuid, queue) do
    snapshots = RankHistoryStore.impl().snapshots(puuid, queue, [])

    games =
      case snapshots do
        [] -> []
        [first | _] -> MatchStore.impl().player_games(puuid, since: first.recorded_at)
      end

    Core.chart(snapshots, games, queue)
  end

  @doc "Chart-Modelle für alle aufgezeichneten Queues (`%{solo_duo: …, flex: …}`)."
  @spec charts(String.t()) :: %{Snapshot.queue() => Chart.t()}
  def charts(puuid), do: Map.new(Core.queues(), &{&1, chart(puuid, &1)})

  defp log_failure(puuid, reason) do
    Logger.warning("Rank history #{puuid}: snapshot not recorded: #{inspect(reason)}")
    :ok
  end
end
