defmodule ElixirLolCode.Sync do
  @moduledoc """
  Imperative Shell: Match-Historie gesuchter Spieler speichern und aktuell halten.

  Jeder gesuchte Spieler wird getrackt (`track/4`) und inkrementell synchronisiert.
  Zusätzlich: manueller Sync (`sync_now/1`), Backfill der Historie bis
  `backfill_target` (Default 1000, `start_backfill/1`) und periodischer Auto-Sync
  (`set_auto_sync/2`, ausgeführt von `ElixirLolCode.Sync.AutoScheduler`).
  Gespeichert wird nur Ranked Solo/Duo (queue 420) inkl. Timeline.

  Pro Spieler läuft höchstens ein `ElixirLolCode.Sync.Worker` (Registry + DynamicSupervisor)
  und darin höchstens ein Lauf gleichzeitig. Status-Änderungen gehen per PubSub an
  `"sync:" <> puuid` als `{:sync_status, %ElixirLolCode.Sync.Status{}}`.

  Alle Entscheidungen trifft `ElixirLolCode.Sync.Core`.
  """

  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Ports.MatchStore
  alias ElixirLolCode.Profiles.Core, as: ProfilesCore
  alias ElixirLolCode.RateLimiter
  alias ElixirLolCode.Sync.{Core, Status, Worker}

  @worker_supervisor ElixirLolCode.Sync.WorkerSupervisor
  @pubsub ElixirLolCode.PubSub
  @track_min_age_ms 60_000

  @doc """
  Trackt einen Spieler (legt den TrackedPlayer an bzw. aktualisiert Name/Tag/Plattform)
  und startet einen Incremental-Sync im Hintergrund – außer der letzte Sync ist weniger
  als eine Minute her. Kehrt sofort zurück.
  """
  @spec track(String.t(), String.t() | nil, String.t() | nil, String.t()) ::
          {:ok, TrackedPlayer.t()}
  def track(puuid, game_name, tag_line, platform) do
    {:ok, tracked} =
      MatchStore.impl().upsert_tracked_player(%TrackedPlayer{
        puuid: puuid,
        game_name: game_name,
        tag_line: tag_line,
        platform: platform
      })

    if Core.sync_on_track?(tracked, now(), @track_min_age_ms) do
      request(puuid, :incremental)
    end

    {:ok, tracked}
  end

  @doc "Startet sofort einen Incremental-Sync (neueste Solo/Duo-Matches)."
  @spec sync_now(String.t()) :: :ok | {:error, :not_tracked}
  def sync_now(puuid), do: request_tracked(puuid, :incremental)

  @doc "Startet bzw. setzt den Backfill der Historie fort (bis `backfill_target`)."
  @spec start_backfill(String.t()) :: :ok | {:error, :not_tracked}
  def start_backfill(puuid), do: request_tracked(puuid, :backfill)

  @doc "Schaltet den periodischen Auto-Sync für einen Spieler an oder aus."
  @spec set_auto_sync(String.t(), boolean()) :: {:ok, Status.t()} | {:error, :not_tracked}
  def set_auto_sync(puuid, enabled) when is_boolean(enabled) do
    case MatchStore.impl().update_tracked_player(puuid, %{auto_sync: enabled}) do
      {:ok, tracked} ->
        case Worker.whereis(puuid) do
          nil -> Worker.broadcast(stored_status(puuid))
          pid -> Worker.tracked_changed(pid, tracked)
        end

        {:ok, %{status(puuid) | auto_sync: enabled}}

      {:error, :not_found} ->
        {:error, :not_tracked}
    end
  end

  @doc "Aktueller Sync-Status (auch für Spieler ohne laufenden Worker)."
  @spec status(String.t()) :: Status.t()
  def status(puuid) do
    case Worker.whereis(puuid) do
      nil -> stored_status(puuid)
      pid -> Worker.status(pid)
    end
  catch
    # Worker beendet sich gerade → gespeicherten Stand liefern
    :exit, _ -> stored_status(puuid)
  end

  @doc """
  Riot-Anfragekontingent des Hosts, über den der Sync dieses Spielers läuft (Match-v5
  auf der Routing-Region, z. B. "europe"). `nil`, wenn der Spieler nicht getrackt ist.
  """
  @spec request_budget(String.t()) :: ElixirLolCode.RateLimit.Budget.t() | nil
  def request_budget(puuid) do
    with %TrackedPlayer{platform: platform} <- MatchStore.impl().get_tracked_player(puuid),
         {:ok, region} <- ProfilesCore.region_for_platform(platform) do
      RateLimiter.budget(region)
    else
      _ -> nil
    end
  end

  @doc "Ungefähr ladbare Matches für eine Anzahl Anfragen (siehe `Sync.Core`)."
  @spec matches_for_requests(non_neg_integer()) :: non_neg_integer()
  defdelegate matches_for_requests(requests), to: Core

  @doc "Fortschritt (gespeicherte Spiele relativ zum Backfill-Ziel) in Prozent oder nil."
  @spec progress_percent(Status.t()) :: non_neg_integer() | nil
  defdelegate progress_percent(status), to: Core

  @doc "Läuft für diesen Status gerade ein Sync?"
  @spec running?(Status.t()) :: boolean()
  def running?(%Status{state: state}), do: state in [:syncing, :backfilling]

  @doc "Abonniert `{:sync_status, %Status{}}`-Nachrichten für einen Spieler."
  @spec subscribe(String.t()) :: :ok | {:error, term()}
  def subscribe(puuid), do: Phoenix.PubSub.subscribe(@pubsub, Worker.topic(puuid))

  @doc "Standardspieler der App (siehe `ElixirLolCode.Sync.Core.default_player/1`) oder `nil`."
  @spec default_player() :: TrackedPlayer.t() | nil
  def default_player, do: MatchStore.impl().list_tracked_players([]) |> Core.default_player()

  @doc """
  Startet Incremental-Syncs für alle Spieler mit `auto_sync`, deren letzter Sync
  mindestens `interval_ms` zurückliegt. Liefert die PUUIDs der gestarteten Spieler.
  """
  @spec sync_due_players(pos_integer()) :: [String.t()]
  def sync_due_players(interval_ms) do
    MatchStore.impl().list_tracked_players(auto_sync: true)
    |> Core.due_for_auto_sync(now(), interval_ms)
    |> Enum.map(fn %TrackedPlayer{puuid: puuid} ->
      request(puuid, :incremental)
      puuid
    end)
  end

  # -- intern ----------------------------------------------------------------

  defp request_tracked(puuid, mode) do
    case MatchStore.impl().get_tracked_player(puuid) do
      nil -> {:error, :not_tracked}
      %TrackedPlayer{} -> request(puuid, mode)
    end
  end

  defp request(puuid, mode) do
    puuid |> ensure_worker() |> Worker.request(mode)
  end

  defp ensure_worker(puuid) do
    case DynamicSupervisor.start_child(@worker_supervisor, {Worker, puuid}) do
      {:ok, pid} -> pid
      {:error, {:already_started, pid}} -> pid
    end
  end

  defp stored_status(puuid) do
    store = MatchStore.impl()

    Core.idle_status(
      puuid,
      store.get_tracked_player(puuid),
      store.count_player_games(puuid, []),
      now()
    )
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
