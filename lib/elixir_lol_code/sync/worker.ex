defmodule ElixirLolCode.Sync.Worker do
  @moduledoc """
  Ein Prozess pro Spieler (registriert in `ElixirLolCode.Sync.Registry` unter der PUUID).

  Hält den aktuellen `Sync.Status`, startet Läufe (`Sync.Runner`) in einem verlinkten
  Task – höchstens einer gleichzeitig; ein Lauf im anderen Modus wird vorgemerkt
  (Entscheidung: `Sync.Core.request/3`) – und sendet jede Status-Änderung per PubSub.
  Der Worker selbst blockiert nie, `status/1` antwortet also auch während eines Laufs.
  """
  use GenServer, restart: :transient

  require Logger

  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Ports.MatchStore
  alias ElixirLolCode.Sync.{Core, Runner, Status}

  @registry ElixirLolCode.Sync.Registry
  @pubsub ElixirLolCode.PubSub

  def start_link(puuid), do: GenServer.start_link(__MODULE__, puuid, name: via(puuid))

  def child_spec(puuid) do
    %{id: {__MODULE__, puuid}, start: {__MODULE__, :start_link, [puuid]}, restart: :transient}
  end

  @doc "Registry-Name des Workers."
  def via(puuid), do: {:via, Registry, {@registry, puuid}}

  @doc "PID des Workers oder nil."
  @spec whereis(String.t()) :: pid() | nil
  def whereis(puuid) do
    case Registry.lookup(@registry, puuid) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  @doc "Fordert einen Lauf an (`:incremental` oder `:backfill`)."
  @spec request(pid(), Status.mode()) :: :ok
  def request(pid, mode), do: GenServer.cast(pid, {:request, mode})

  @spec status(pid()) :: Status.t()
  def status(pid), do: GenServer.call(pid, :status)

  @doc "Übernimmt geänderte Spieler-Einstellungen (z. B. auto_sync) in den Status."
  @spec tracked_changed(pid(), TrackedPlayer.t()) :: :ok
  def tracked_changed(pid, tracked), do: GenServer.cast(pid, {:tracked, tracked})

  @doc "PubSub-Topic eines Spielers."
  @spec topic(String.t()) :: String.t()
  def topic(puuid), do: "sync:" <> puuid

  @doc "Sendet `{:sync_status, status}` an alle Abonnenten des Spielers."
  @spec broadcast(Status.t()) :: :ok | {:error, term()}
  def broadcast(%Status{} = status),
    do: Phoenix.PubSub.broadcast(@pubsub, topic(status.puuid), {:sync_status, status})

  # -- GenServer -------------------------------------------------------------

  @impl true
  def init(puuid) do
    # Damit ein abstürzender Lauf-Task den Worker nicht mitreißt (→ Status :error).
    Process.flag(:trap_exit, true)
    store = MatchStore.impl()
    tracked = store.get_tracked_player(puuid)
    status = Core.idle_status(puuid, tracked, store.count_player_games(puuid, []), now())
    {:ok, %{puuid: puuid, status: status, running: nil, pending: nil, task: nil, run_ref: nil}}
  end

  @impl true
  def handle_call(:status, _from, state), do: {:reply, state.status, state}

  @impl true
  def handle_cast({:request, mode}, state) do
    case Core.request(state.running, state.pending, mode) do
      {:start, mode} -> {:noreply, start_run(state, mode)}
      {:pending, pending} -> {:noreply, %{state | pending: pending}}
    end
  end

  def handle_cast({:tracked, tracked}, state) do
    {:noreply, put_status(state, Core.put_tracked(state.status, tracked))}
  end

  @impl true
  def handle_info({:progress, ref, status}, %{run_ref: ref} = state) do
    {:noreply, put_status(state, status)}
  end

  def handle_info({ref, %Status{} = status}, %{task: %Task{ref: ref}} = state) do
    Process.demonitor(ref, [:flush])
    {:noreply, state |> put_status(status) |> run_finished()}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{task: %Task{ref: ref}} = state) do
    Logger.error("Sync #{state.puuid}: run crashed: #{inspect(reason)}")
    status = %{state.status | state: :error, error: {:crash, reason}, updated_at: now()}
    {:noreply, state |> put_status(status) |> run_finished()}
  end

  def handle_info({:EXIT, _pid, _reason}, state), do: {:noreply, state}
  def handle_info(_message, state), do: {:noreply, state}

  # -- intern ----------------------------------------------------------------

  defp start_run(state, mode) do
    worker = self()
    run_ref = make_ref()

    task =
      Task.async(fn ->
        notify = fn status -> send(worker, {:progress, run_ref, status}) end
        Runner.run(state.puuid, mode, notify)
      end)

    %{state | running: mode, task: task, run_ref: run_ref}
  end

  defp run_finished(state) do
    state = %{state | running: nil, task: nil, run_ref: nil}

    case state.pending do
      nil -> state
      mode -> start_run(%{state | pending: nil}, mode)
    end
  end

  defp put_status(state, status) do
    broadcast(status)
    %{state | status: status}
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
