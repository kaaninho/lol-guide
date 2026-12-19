defmodule ElixirLolCode.Sync.AutoScheduler do
  @moduledoc """
  Startet periodisch Incremental-Syncs für Spieler mit `auto_sync = true`
  (`ElixirLolCode.Sync.sync_due_players/1`).

  Intervall: `config :elixir_lol_code, :auto_sync_interval_ms` (Default 15 min);
  `nil` oder `false` deaktiviert den Scheduler (Test). Geprüft wird höchstens jede
  Minute (`Sync.Core.tick_ms/1`), fällig ist ein Spieler erst, wenn sein letzter Sync
  mindestens ein Intervall her ist.
  """
  use GenServer

  require Logger

  alias ElixirLolCode.Sync
  alias ElixirLolCode.Sync.Core

  @default_interval_ms :timer.minutes(15)

  @doc "Optionen: `:interval_ms` (überschreibt die Konfiguration), `:name`."
  def start_link(opts \\ []) do
    interval =
      Keyword.get_lazy(opts, :interval_ms, fn ->
        Application.get_env(:elixir_lol_code, :auto_sync_interval_ms, @default_interval_ms)
      end)

    case interval do
      ms when is_integer(ms) and ms > 0 ->
        GenServer.start_link(__MODULE__, ms, name: Keyword.get(opts, :name, __MODULE__))

      _disabled ->
        :ignore
    end
  end

  @doc """
  Ändert das Intervall zur Laufzeit (Einstellungsseite); wirkt ab dem nächsten Tick.
  `{:error, :not_running}`, wenn der Scheduler nicht läuft (z. B. per Config aus).
  """
  @spec set_interval(pos_integer(), GenServer.server()) :: :ok | {:error, :not_running}
  def set_interval(ms, server \\ __MODULE__) when is_integer(ms) and ms > 0 do
    GenServer.call(server, {:set_interval, ms})
  catch
    :exit, _reason -> {:error, :not_running}
  end

  @impl true
  def init(interval_ms) do
    schedule(interval_ms)
    {:ok, %{interval_ms: interval_ms}}
  end

  @impl true
  def handle_call({:set_interval, ms}, _from, state),
    do: {:reply, :ok, %{state | interval_ms: ms}}

  @impl true
  def handle_info(:tick, state) do
    case Sync.sync_due_players(state.interval_ms) do
      [] -> :ok
      puuids -> Logger.info("Auto-sync started for #{length(puuids)} player(s)")
    end

    schedule(state.interval_ms)
    {:noreply, state}
  rescue
    exception ->
      Logger.error("Auto-sync tick failed: #{Exception.message(exception)}")
      schedule(state.interval_ms)
      {:noreply, state}
  end

  defp schedule(interval_ms), do: Process.send_after(self(), :tick, Core.tick_ms(interval_ms))
end
