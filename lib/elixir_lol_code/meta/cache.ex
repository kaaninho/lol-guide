defmodule ElixirLolCode.Meta.Cache do
  @moduledoc """
  Kurzlebiger Lese-Cache der Meta-Lese-API (`ElixirLolCode.Meta`): eine öffentliche
  ETS-Tabelle, die diesem Prozess gehört (nur Besitzer, keine Logik).

  Einträge `{key, läuft_ab_ms, wert}`; abgelaufene werden beim nächsten Lesen ersetzt.
  Warum ETS statt `:persistent_term`: Die Schlüssel sind viele (Champion × Rolle × Gegner)
  und ändern sich alle paar Minuten – jedes `persistent_term.put` würde einen globalen GC
  auslösen. ETS liest nebenläufig (`read_concurrency`) ohne Kopie-Aufwand durch einen Prozess.

  Läuft der Prozess nicht (z. B. in einem Skript), wird ohne Cache gerechnet.
  """
  use GenServer

  @table __MODULE__

  def start_link(_opts \\ []), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Wert zu `key` aus dem Cache, sonst `fun.()` berechnen und für `ttl_ms` merken.
  `ttl_ms` 0 → kein Cache.
  """
  @spec fetch(term(), non_neg_integer(), (-> value)) :: value when value: term()
  def fetch(_key, 0, fun), do: fun.()

  def fetch(key, ttl_ms, fun) do
    now = System.monotonic_time(:millisecond)

    case lookup(key) do
      {:ok, expires, value} when expires > now ->
        value

      :no_table ->
        fun.()

      _missing_or_stale ->
        value = fun.()
        :ets.insert(@table, {key, now + ttl_ms, value})
        value
    end
  end

  @doc "Leert den Cache (z. B. in Tests)."
  @spec clear() :: :ok
  def clear do
    if :ets.whereis(@table) != :undefined, do: :ets.delete_all_objects(@table)
    :ok
  end

  defp lookup(key) do
    case :ets.lookup(@table, key) do
      [{^key, expires, value}] -> {:ok, expires, value}
      [] -> :missing
    end
  rescue
    ArgumentError -> :no_table
  end

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, nil}
  end
end
