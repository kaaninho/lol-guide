defmodule ElixirLolCode.RateLimiter do
  @moduledoc """
  Imperative Shell um `ElixirLolCode.RateLimit.Core`: app-weiter Rate-Limiter.

  `acquire/2` blockiert den AUFRUFER, bis für den Schlüssel (z. B. Riot-Host) ein
  Request erlaubt ist. Der GenServer selbst schläft nie: wartende Aufrufer werden pro
  Schlüssel in einer Queue geparkt und per Timer freigegeben – andere Schlüssel laufen
  ungehindert weiter.

  ## Prioritäten

  `:interactive` (Default, z. B. Profilseite) wird vor `:background` (Sync-Worker)
  bedient. Hintergrund-Requests dürfen zudem nur einen Anteil (`background_share`,
  Default 0.8) jedes Limits nutzen, damit die Profilseite auch während eines langen
  Backfills Budget hat. Ein Prozess markiert sich mit `put_priority(:background)`.

  ## Konfiguration

      config :elixir_lol_code, ElixirLolCode.RateLimiter,
        limits: [{20, 1_000}, {100, 120_000}],
        background_share: 0.8
  """
  use GenServer

  alias ElixirLolCode.RateLimit.Core

  @default_limits [{20, 1_000}, {100, 120_000}]
  @default_background_share 0.8
  @priority_key {__MODULE__, :priority}

  @type priority :: :interactive | :background

  # -- API -------------------------------------------------------------------

  @doc """
  Startet den Limiter. Optionen: `:name` (Default `#{inspect(__MODULE__)}`), `:limits`,
  `:background_share` (Defaults aus der App-Konfiguration).
  """
  def start_link(opts \\ []) do
    config = Application.get_env(:elixir_lol_code, __MODULE__, [])
    name = Keyword.get(opts, :name, __MODULE__)

    init_arg = %{
      limits: Keyword.get(opts, :limits, Keyword.get(config, :limits, @default_limits)),
      background_share:
        Keyword.get(
          opts,
          :background_share,
          Keyword.get(config, :background_share, @default_background_share)
        )
    }

    GenServer.start_link(__MODULE__, init_arg, name: name)
  end

  @doc """
  Blockiert, bis ein Request für `key` erlaubt ist, und verbucht ihn.

  Optionen: `:priority` (Default: `priority/0` des aufrufenden Prozesses),
  `:server` (Default `#{inspect(__MODULE__)}`).
  """
  @spec acquire(term(), keyword()) :: :ok
  def acquire(key, opts \\ []) do
    server = Keyword.get(opts, :server, __MODULE__)
    priority = Keyword.get(opts, :priority, priority())
    GenServer.call(server, {:acquire, key, priority}, :infinity)
  end

  @doc "Sperrt `key` für `ms` Millisekunden (z. B. nach HTTP 429)."
  @spec penalize(term(), non_neg_integer(), keyword()) :: :ok
  def penalize(key, ms, opts \\ []) do
    GenServer.cast(Keyword.get(opts, :server, __MODULE__), {:penalize, key, ms})
  end

  @doc """
  Momentaufnahme des Kontingents für `key` (siehe `ElixirLolCode.RateLimit.Budget`),
  inkl. `background_share`. Verbucht nichts. Option `:server`.
  """
  @spec budget(term(), keyword()) :: ElixirLolCode.RateLimit.Budget.t()
  def budget(key, opts \\ []) do
    GenServer.call(Keyword.get(opts, :server, __MODULE__), {:budget, key})
  end

  @doc """
  Ändert den Hintergrundanteil zur Laufzeit (Einstellungsseite). Wartende
  Hintergrund-Requests werden danach neu geprüft. Option `:server`.
  """
  @spec set_background_share(float(), keyword()) :: :ok
  def set_background_share(share, opts \\ [])
      when is_number(share) and share > 0 and share <= 1 do
    GenServer.call(Keyword.get(opts, :server, __MODULE__), {:set_background_share, share})
  end

  @doc "Setzt die Priorität für Requests des aufrufenden Prozesses."
  @spec put_priority(priority()) :: :ok
  def put_priority(priority) when priority in [:interactive, :background] do
    Process.put(@priority_key, priority)
    :ok
  end

  @doc "Priorität des aufrufenden Prozesses (Default `:interactive`)."
  @spec priority() :: priority()
  def priority, do: Process.get(@priority_key, :interactive)

  # -- GenServer -------------------------------------------------------------

  @impl true
  def init(%{limits: limits, background_share: share}) do
    {:ok, %{core: Core.new(limits), share: share, queues: %{}, timers: %{}}}
  end

  @impl true
  def handle_call({:acquire, key, priority}, from, state) do
    state = update_in(state.queues, &enqueue(&1, key, priority, from))
    {:noreply, drain(state, key)}
  end

  def handle_call({:set_background_share, share}, _from, state) do
    state = %{state | share: share}
    {:reply, :ok, Enum.reduce(Map.keys(state.queues), state, &drain(&2, &1))}
  end

  def handle_call({:budget, key}, _from, state) do
    budget = %{Core.budget(state.core, key, now()) | background_share: state.share}
    {:reply, budget, state}
  end

  @impl true
  def handle_cast({:penalize, key, ms}, state) do
    state = %{state | core: Core.penalize(state.core, key, now() + ms)}
    {:noreply, drain(state, key)}
  end

  @impl true
  def handle_info({:drain, key}, state) do
    state = %{state | timers: Map.delete(state.timers, key)}
    {:noreply, drain(state, key)}
  end

  # -- intern ----------------------------------------------------------------

  defp enqueue(queues, key, priority, from) do
    key_queues = Map.get(queues, key, %{interactive: :queue.new(), background: :queue.new()})
    Map.put(queues, key, Map.update!(key_queues, priority, &:queue.in(from, &1)))
  end

  # Gibt so viele Wartende frei wie erlaubt; sonst Timer auf die nötige Wartezeit.
  defp drain(state, key) do
    case next_waiter(state, key) do
      nil ->
        %{state | queues: Map.delete(state.queues, key)}

      {priority, {pid, _} = from} ->
        if Process.alive?(pid) do
          share = if priority == :background, do: state.share, else: 1.0

          case Core.check(state.core, key, now(), share: share) do
            {:ok, core} ->
              GenServer.reply(from, :ok)
              state |> Map.put(:core, core) |> pop_waiter(key, priority) |> drain(key)

            {:wait, ms} ->
              schedule(state, key, ms)
          end
        else
          state |> pop_waiter(key, priority) |> drain(key)
        end
    end
  end

  defp next_waiter(state, key) do
    with %{interactive: interactive, background: background} <- Map.get(state.queues, key) do
      case {:queue.peek(interactive), :queue.peek(background)} do
        {{:value, from}, _} -> {:interactive, from}
        {:empty, {:value, from}} -> {:background, from}
        {:empty, :empty} -> nil
      end
    end
  end

  defp pop_waiter(state, key, priority) do
    update_in(state.queues[key][priority], &:queue.drop/1)
  end

  defp schedule(state, key, ms) do
    if ref = state.timers[key], do: Process.cancel_timer(ref)
    ref = Process.send_after(self(), {:drain, key}, ms)
    %{state | timers: Map.put(state.timers, key, ref)}
  end

  defp now, do: System.monotonic_time(:millisecond)
end
