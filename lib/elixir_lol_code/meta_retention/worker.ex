defmodule ElixirLolCode.MetaRetention.Worker do
  @moduledoc """
  Löst `MetaRetention.run/2` periodisch aus: zuerst nach `initial_delay_ms` (Default 2 min,
  damit der Serverstart nicht gebremst wird), danach alle `interval_ms` (Default 1 h).
  Läuft unter `MetaCrawl.Supervisor`, nur bei `:meta_retention, enabled: true` (im Test aus).

  Optionen (v. a. für Tests): `:name`, `:interval_ms`, `:initial_delay_ms` und alles, was
  `MetaRetention.run/2` versteht (`keep_patches`, `finished_jobs_days`, Stores).
  """
  use GenServer

  require Logger

  alias ElixirLolCode.MetaRetention

  @default_interval_ms :timer.hours(1)
  @default_initial_delay_ms :timer.minutes(2)

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @impl true
  def init(opts) do
    opts = Keyword.merge(MetaRetention.config(), opts)

    Process.send_after(
      self(),
      :run,
      Keyword.get(opts, :initial_delay_ms, @default_initial_delay_ms)
    )

    {:ok, opts}
  end

  @impl true
  def handle_info(:run, opts) do
    run(opts)
    Process.send_after(self(), :run, Keyword.get(opts, :interval_ms, @default_interval_ms))
    {:noreply, opts}
  end

  # Ein Fehler beim Aufräumen soll den nächsten Versuch nicht verhindern.
  defp run(opts) do
    MetaRetention.run(DateTime.utc_now(), opts)
  rescue
    error -> Logger.warning("Meta-Bereinigung abgebrochen: #{Exception.message(error)}")
  end
end
