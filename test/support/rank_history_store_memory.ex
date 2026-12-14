defmodule ElixirLolCode.Adapters.RankHistoryStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.RankHistoryStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  """
  @behaviour ElixirLolCode.Ports.RankHistoryStore

  use Agent

  alias ElixirLolCode.RankHistory.Snapshot

  def start_link(_opts \\ []), do: Agent.start_link(fn -> %{} end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> %{} end)

  @impl true
  def record_snapshot(%Snapshot{} = snapshot) do
    Agent.update(__MODULE__, fn state ->
      # Liste je {puuid, queue} in Einfügereihenfolge (neueste zuletzt)
      Map.update(state, {snapshot.puuid, snapshot.queue}, [snapshot], &(&1 ++ [snapshot]))
    end)
  end

  @impl true
  def latest_snapshot(puuid, queue) do
    puuid |> sorted(queue) |> List.last()
  end

  @impl true
  def snapshots(puuid, queue, opts \\ []) do
    all =
      case Keyword.get(opts, :since) do
        nil ->
          sorted(puuid, queue)

        since ->
          Enum.filter(sorted(puuid, queue), &(DateTime.compare(&1.recorded_at, since) != :lt))
      end

    case Keyword.get(opts, :limit) do
      nil -> all
      limit -> Enum.take(all, -limit)
    end
  end

  # Stabil sortiert: bei gleichem Zeitpunkt gilt die Einfügereihenfolge (wie `id` in SQLite).
  defp sorted(puuid, queue) do
    __MODULE__
    |> Agent.get(&Map.get(&1, {puuid, queue}, []))
    |> Enum.sort_by(& &1.recorded_at, DateTime)
  end
end
