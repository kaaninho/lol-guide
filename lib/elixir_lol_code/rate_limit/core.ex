defmodule ElixirLolCode.RateLimit.Core do
  @moduledoc """
  Functional Core: Sliding-Window-Rate-Limiting für mehrere Limits pro Schlüssel.

  Ein Limit ist `{max_requests, window_ms}`, z. B. `[{20, 1_000}, {100, 120_000}]`
  (Riot-Development-Key). Pro Schlüssel (z. B. Riot-Host `"europe"`, `"euw1"`) werden die
  Zeitstempel der erlaubten Requests gemerkt; ein Request ist erlaubt, wenn in KEINEM
  Fenster `(now - window, now]` bereits `max_requests` liegen ("sliding log": hält jedes
  beliebig ausgerichtete Fenster ein, also auch Riots feste Fenster).

  Zusätzlich kann ein Schlüssel bis zu einem Zeitpunkt gesperrt werden (`penalize/3`,
  z. B. nach einem 429 mit `Retry-After`).

  Option `:share` (0 < share ≤ 1) begrenzt einen Request auf einen Anteil jedes Limits
  (`max(1, floor(max * share))`) – so kann Hintergrundarbeit Budget für interaktive
  Requests übrig lassen.

  Für die Anzeige (`budget/3`) werden Treffer eine Stunde lang aufbewahrt
  (`@stats_window_ms`), auch wenn alle Limits kürzere Fenster haben.

  Rein: die aktuelle Zeit (`now_ms`, monoton) kommt immer als Argument.
  """

  alias ElixirLolCode.RateLimit.Budget

  @stats_window_ms 3_600_000

  @enforce_keys [:limits]
  defstruct limits: [], keys: %{}

  @type limit :: {pos_integer(), pos_integer()}
  @type key :: term()
  @type bucket :: %{hits: [integer()], blocked_until: integer() | nil}
  @type t :: %__MODULE__{limits: [limit()], keys: %{optional(key()) => bucket()}}

  @doc "Neuer Zustand mit den gegebenen Limits."
  @spec new([limit()]) :: t()
  def new(limits) when is_list(limits) and limits != [] do
    Enum.each(limits, fn
      {max, window} when is_integer(max) and max > 0 and is_integer(window) and window > 0 -> :ok
      other -> raise ArgumentError, "invalid limit: #{inspect(other)}"
    end)

    %__MODULE__{limits: limits}
  end

  @doc """
  Prüft, ob für `key` zum Zeitpunkt `now_ms` ein Request erlaubt ist.

  `{:ok, state}` verbucht den Request; `{:wait, ms}` (ms ≥ 1) sagt, wie lange
  mindestens zu warten ist (der Zustand bleibt unverändert).
  """
  @spec check(t(), key(), integer(), keyword()) :: {:ok, t()} | {:wait, pos_integer()}
  def check(%__MODULE__{} = state, key, now_ms, opts \\ []) do
    share = Keyword.get(opts, :share, 1.0)
    bucket = state |> bucket(key) |> prune(now_ms, retention(state))

    case wait_ms(bucket, state.limits, now_ms, share) do
      0 ->
        bucket = %{bucket | hits: [now_ms | bucket.hits]}
        {:ok, put_bucket(state, key, bucket)}

      wait ->
        {:wait, wait}
    end
  end

  @doc """
  Sperrt `key` bis `until_ms` (z. B. `now + Retry-After`). Eine bestehende längere
  Sperre bleibt erhalten.
  """
  @spec penalize(t(), key(), integer()) :: t()
  def penalize(%__MODULE__{} = state, key, until_ms) do
    bucket = bucket(state, key)
    blocked_until = max(bucket.blocked_until || until_ms, until_ms)
    put_bucket(state, key, %{bucket | blocked_until: blocked_until})
  end

  @doc "Anzahl verbuchter Requests für `key` im Fenster `window_ms` bis `now_ms`."
  @spec usage(t(), key(), integer(), pos_integer()) :: non_neg_integer()
  def usage(%__MODULE__{} = state, key, now_ms, window_ms) do
    state |> bucket(key) |> Map.fetch!(:hits) |> Enum.count(&(&1 > now_ms - window_ms))
  end

  @doc """
  Kontingent für `key` zum Zeitpunkt `now_ms`: pro Limit belegt/frei, dazu die
  ungefähre Restmenge der nächsten Stunde (siehe `ElixirLolCode.RateLimit.Budget`).
  """
  @spec budget(t(), key(), integer()) :: Budget.t()
  def budget(%__MODULE__{} = state, key, now_ms) do
    bucket = state |> bucket(key) |> prune(now_ms, retention(state))

    windows =
      Enum.map(state.limits, fn {max, window} ->
        used = Enum.count(bucket.hits, &(&1 > now_ms - window))
        %{max: max, window_ms: window, used: used, remaining: max(max - used, 0)}
      end)

    capacity = hour_capacity(state.limits)
    hour_used = Enum.count(bucket.hits, &(&1 > now_ms - @stats_window_ms))

    %Budget{
      key: key,
      windows: windows,
      hour_capacity: capacity,
      hour_used: hour_used,
      hour_remaining: max(capacity - hour_used, 0),
      blocked_ms: if(bucket.blocked_until, do: bucket.blocked_until - now_ms, else: 0)
    }
  end

  @doc "Höchstens mögliche Anfragen pro Stunde bei dauerhafter Auslastung (strengstes Limit)."
  @spec hour_capacity([limit()]) :: non_neg_integer()
  def hour_capacity(limits) do
    limits |> Enum.map(fn {max, window} -> div(max * @stats_window_ms, window) end) |> Enum.min()
  end

  @doc "Entfernt Schlüssel ohne relevante Treffer und ohne aktive Sperre (Speicher)."
  @spec prune_all(t(), integer()) :: t()
  def prune_all(%__MODULE__{} = state, now_ms) do
    retention = retention(state)

    keys =
      for {key, bucket} <- state.keys,
          bucket = prune(bucket, now_ms, retention),
          bucket.hits != [] or bucket.blocked_until != nil,
          into: %{},
          do: {key, bucket}

    %{state | keys: keys}
  end

  # -- intern ------------------------------------------------------------------

  defp bucket(state, key), do: Map.get(state.keys, key, %{hits: [], blocked_until: nil})

  defp put_bucket(state, key, bucket), do: %{state | keys: Map.put(state.keys, key, bucket)}

  # Treffer so lange behalten, wie das längste Limit-Fenster oder die Stunden-Statistik braucht.
  defp retention(state),
    do: state.limits |> Enum.map(&elem(&1, 1)) |> Enum.max() |> max(@stats_window_ms)

  # hits sind absteigend sortiert (neuester zuerst)
  defp prune(bucket, now_ms, max_window) do
    hits = Enum.take_while(bucket.hits, &(&1 > now_ms - max_window))

    blocked_until =
      if bucket.blocked_until && bucket.blocked_until > now_ms, do: bucket.blocked_until

    %{bucket | hits: hits, blocked_until: blocked_until}
  end

  defp wait_ms(bucket, limits, now_ms, share) do
    penalty_wait = if bucket.blocked_until, do: bucket.blocked_until - now_ms, else: 0

    limits
    |> Enum.map(fn {max, window} ->
      window_wait(bucket.hits, effective(max, share), window, now_ms)
    end)
    |> Enum.max()
    |> max(penalty_wait)
  end

  defp effective(max, share), do: max(1, floor(max * share))

  defp window_wait(hits, max, window, now_ms) do
    in_window = Enum.take_while(hits, &(&1 > now_ms - window))

    if length(in_window) < max do
      0
    else
      # Der `max`-jüngste Treffer muss aus dem Fenster fallen, damit wieder Platz ist.
      oldest_blocking = Enum.at(in_window, max - 1)
      max(oldest_blocking + window - now_ms, 1)
    end
  end
end
