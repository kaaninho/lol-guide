defmodule ElixirLolCode.MetaCrawl.Runner do
  @moduledoc """
  Imperative Shell: arbeitet die Warteschlange des Meta-Crawlers ab (ein GenServer).

  Ein Arbeitsschritt (`step/2`) läuft in einem verlinkten Task mit Rate-Limiter-Priorität
  `:background`, damit `info/1`, `pause/1` und `resume/1` immer sofort antworten:

  1. Weniger als `low_water` (20) Spiele offen → `MetaCrawl.Planner.plan/1`.
  2. Nächstes Spiel (`CrawlStore.next_matches(1)`) → `match/2` + `timeline/2` (Region des
     Jobs) → `Meta.Ingest.ingest/3` → `CrawlStore.finish_match/2` →
     `Planner.feedback/3` mit allen Teilnehmern des Roh-Matches.

  Danach entscheidet `Runner.Core.after_step/3` über Zustand und Wartezeit: nach einem
  Spiel sofort weiter (der Rate-Limiter bremst), ohne Arbeit `idle_ms`, nach 429
  `rate_limited_ms`, nach Fehlern wachsender Backoff. Pausieren ist dauerhaft
  (`CrawlStore` Schlüssel `"runner"`); ein laufender Schritt wird noch zu Ende geführt.

  Statusmeldungen `{:meta_crawl, %MetaCrawl.Status{}}` gehen per PubSub raus: bei jedem
  Zustandswechsel sofort, sonst höchstens alle `broadcast_ms` (2 s).

  Optionen (v. a. für Tests): `:name`, `:initial_delay_ms` (Default 5 s), die Wartezeiten
  aus `Runner.Core.default_opts/0`, Abhängigkeiten `:crawl_store`, `:meta_store`,
  `:riot_api` (Default: konfigurierte Ports) und Funktionen `:plan` (`fn now -> … end`),
  `:feedback` (`fn job, participants, now -> … end`), `:ingest` (`fn match, timeline, tier -> … end`).
  """
  use GenServer

  require Logger

  alias ElixirLolCode.Meta.Ingest
  alias ElixirLolCode.MetaCrawl
  alias ElixirLolCode.MetaCrawl.{MatchJob, Planner}
  alias ElixirLolCode.MetaCrawl.Runner.Core
  alias ElixirLolCode.Ports.{CrawlStore, MetaStore, RiotApi}
  alias ElixirLolCode.RateLimiter

  @state_key "runner"
  @default_initial_delay_ms 5_000

  # -- API -------------------------------------------------------------------

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "Was der Runner über sich weiß (`Runner.Core.info/0`), `nil` wenn er nicht läuft."
  @spec info(GenServer.server()) :: Core.info() | nil
  def info(server \\ __MODULE__) do
    if alive?(server), do: GenServer.call(server, :info), else: nil
  catch
    :exit, _ -> nil
  end

  @doc "Pausiert (dauerhaft). `{:error, :not_running}`, wenn der Runner nicht läuft."
  @spec pause(GenServer.server()) :: :ok | {:error, :not_running}
  def pause(server \\ __MODULE__), do: call_if_alive(server, {:set_paused, true})

  @doc "Setzt fort. `{:error, :not_running}`, wenn der Runner nicht läuft."
  @spec resume(GenServer.server()) :: :ok | {:error, :not_running}
  def resume(server \\ __MODULE__), do: call_if_alive(server, {:set_paused, false})

  @doc "Schlüssel des dauerhaften Runner-Zustands im `CrawlStore`."
  @spec state_key() :: String.t()
  def state_key, do: @state_key

  defp call_if_alive(server, message) do
    if alive?(server), do: GenServer.call(server, message), else: {:error, :not_running}
  catch
    :exit, _ -> {:error, :not_running}
  end

  defp alive?(server) when is_pid(server), do: Process.alive?(server)
  defp alive?(server), do: GenServer.whereis(server) != nil

  # -- GenServer -------------------------------------------------------------

  @impl true
  def init(opts) do
    # Ein abstürzender Arbeitsschritt soll den Runner nicht mitreißen.
    Process.flag(:trap_exit, true)
    deps = deps(opts)
    info = Core.initial_info(deps.crawl_store.get_state(@state_key), now())

    state = %{
      info: info,
      opts: Core.opts(opts),
      deps: deps,
      task: nil,
      timer: nil,
      last_broadcast_ms: nil
    }

    state =
      if info.state == :paused,
        do: state,
        else: schedule(state, Keyword.get(opts, :initial_delay_ms, @default_initial_delay_ms))

    {:ok, state}
  end

  @impl true
  def handle_call(:info, _from, state), do: {:reply, state.info, state}

  def handle_call({:set_paused, paused}, _from, state) do
    :ok = state.deps.crawl_store.put_state(@state_key, Core.saved_state(paused))
    {:reply, :ok, set_paused(state, paused)}
  end

  @impl true
  def handle_info(:tick, state) do
    state = %{state | timer: nil}

    if state.info.state == :paused or state.task do
      {:noreply, state}
    else
      {:noreply, start_step(state)}
    end
  end

  def handle_info({ref, outcome}, %{task: %Task{ref: ref}} = state) do
    Process.demonitor(ref, [:flush])
    {:noreply, step_finished(state, outcome)}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{task: %Task{ref: ref}} = state) do
    Logger.error("Meta crawl: step crashed: #{inspect(reason)}")
    {:noreply, step_finished(state, {:error, {:crash, reason}})}
  end

  def handle_info({:EXIT, _pid, _reason}, state), do: {:noreply, state}
  def handle_info(_message, state), do: {:noreply, state}

  # -- Arbeitsschritt (läuft im Task) -----------------------------------------

  @doc false
  # Ein Schritt: ggf. planen, dann höchstens ein Spiel laden und auswerten.
  @spec step(map(), map()) :: Core.outcome()
  def step(deps, opts) do
    now = now()
    store = deps.crawl_store

    {plan_result, next} =
      case store.next_matches(opts.low_water) do
        pending when length(pending) >= opts.low_water ->
          {{:ok, 0}, List.first(pending)}

        _pending ->
          result = deps.plan.(now)
          {result, List.first(store.next_matches(1))}
      end

    case {next, plan_result} do
      {%MatchJob{} = job, _} -> process(job, deps, now)
      {nil, {:error, :rate_limited}} -> :rate_limited
      {nil, {:error, reason}} -> {:error, reason}
      {nil, _} -> :idle
    end
  end

  defp process(job, deps, now) do
    riot = deps.riot_api

    with {:ok, match} <- riot.match(job.match_id, job.region),
         {:ok, timeline} <- fetch_timeline(riot, job) do
      result = ingest(deps, match, timeline, job)

      case Core.job_status(result) do
        :keep ->
          {:error, elem(result, 1)}

        status ->
          :ok = deps.crawl_store.finish_match(job.match_id, status)
          feedback(deps, job, Core.participants(match), now)
          {:processed, status}
      end
    else
      {:error, reason} -> fetch_failed(job, reason, deps)
    end
  end

  # Fehlende Timeline (selten) ist kein Grund, das Spiel zu verwerfen.
  defp fetch_timeline(riot, job) do
    case riot.timeline(job.match_id, job.region) do
      {:ok, timeline} -> {:ok, timeline}
      {:error, :not_found} -> {:ok, nil}
      error -> error
    end
  end

  defp fetch_failed(job, reason, deps) do
    case Core.fetch_error(reason) do
      :skip ->
        :ok = deps.crawl_store.finish_match(job.match_id, :skipped)
        {:processed, :skipped}

      :retry ->
        :rate_limited

      :keep ->
        {:error, reason}

      :fail ->
        :ok = deps.crawl_store.finish_match(job.match_id, :failed)
        {:error, reason}
    end
  end

  defp ingest(deps, match, timeline, job) do
    deps.ingest.(match, timeline, job.tier)
  rescue
    exception ->
      Logger.error(
        "Meta crawl: ingest of #{job.match_id} raised: " <>
          Exception.format(:error, exception, __STACKTRACE__)
      )

      {:error, {:exception, exception}}
  end

  defp feedback(deps, job, participants, now) do
    deps.feedback.(job, participants, now)
  rescue
    exception ->
      Logger.error(
        "Meta crawl: planner feedback for #{job.match_id} raised: " <>
          Exception.format(:error, exception, __STACKTRACE__)
      )
  end

  # -- intern ----------------------------------------------------------------

  defp start_step(state) do
    %{deps: deps, opts: opts} = state

    task =
      Task.async(fn ->
        RateLimiter.put_priority(:background)
        step(deps, opts)
      end)

    %{state | task: task}
  end

  defp step_finished(state, outcome) do
    log_outcome(outcome)
    old = state.info.state

    {info, wait_ms} =
      Core.after_step(state.info, outcome, %{now_ms: now_ms(), now: now(), opts: state.opts})

    state = %{state | task: nil}

    if old == :paused do
      state |> Map.put(:info, %{info | state: :paused}) |> maybe_broadcast(old)
    else
      state |> Map.put(:info, info) |> schedule(wait_ms) |> maybe_broadcast(old)
    end
  end

  defp set_paused(state, true) do
    old = state.info.state
    state = cancel_timer(state)
    info = %{state.info | state: :paused, updated_at: now()}
    maybe_broadcast(%{state | info: info}, old)
  end

  defp set_paused(%{info: %{state: :paused}} = state, false) do
    info = %{state.info | state: :waiting, consecutive_errors: 0, updated_at: now()}
    state = %{state | info: info}
    state = if state.task, do: state, else: schedule(state, 0)
    maybe_broadcast(state, :paused)
  end

  defp set_paused(state, false), do: state

  defp log_outcome({:error, reason}),
    do: Logger.warning("Meta crawl: #{Core.format_error(reason)}")

  defp log_outcome(_outcome), do: :ok

  defp schedule(state, ms) do
    state = cancel_timer(state)
    %{state | timer: Process.send_after(self(), :tick, ms)}
  end

  defp cancel_timer(%{timer: nil} = state), do: state

  defp cancel_timer(state) do
    Process.cancel_timer(state.timer)
    %{state | timer: nil}
  end

  defp maybe_broadcast(state, old_state) do
    now_ms = now_ms()

    if Core.broadcast?(old_state, state.info.state, state.last_broadcast_ms, now_ms, state.opts) do
      broadcast(state, now_ms)
      %{state | last_broadcast_ms: now_ms}
    else
      state
    end
  end

  # Eine Statusmeldung darf den Runner nie zum Absturz bringen (z. B. DB gesperrt).
  defp broadcast(state, now_ms) do
    status =
      Core.status(
        state.info,
        state.deps.crawl_store.counts(),
        state.deps.meta_store.patch_summary(),
        now_ms,
        state.deps.crawl_store.done_since(DateTime.add(DateTime.utc_now(), -1, :hour))
      )

    Phoenix.PubSub.broadcast(ElixirLolCode.PubSub, MetaCrawl.topic(), {:meta_crawl, status})
  rescue
    exception ->
      Logger.error("Meta crawl: status broadcast failed: #{Exception.message(exception)}")
  end

  defp deps(opts) do
    %{
      crawl_store: Keyword.get_lazy(opts, :crawl_store, &CrawlStore.impl/0),
      meta_store: Keyword.get_lazy(opts, :meta_store, &MetaStore.impl/0),
      riot_api: Keyword.get_lazy(opts, :riot_api, &RiotApi.impl/0),
      plan: Keyword.get(opts, :plan, &Planner.plan/1),
      feedback: Keyword.get(opts, :feedback, &Planner.feedback/3),
      ingest: Keyword.get(opts, :ingest, &Ingest.ingest/3)
    }
  end

  defp now, do: DateTime.utc_now()
  defp now_ms, do: System.system_time(:millisecond)
end
