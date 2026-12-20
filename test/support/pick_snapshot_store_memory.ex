defmodule ElixirLolCode.Adapters.PickSnapshotStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.PickSnapshotStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  """
  @behaviour ElixirLolCode.Ports.PickSnapshotStore

  use Agent

  alias ElixirLolCode.PickFeedback.Snapshot

  def start_link(_opts \\ []),
    do: Agent.start_link(fn -> %{next_id: 1, snapshots: %{}} end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> %{next_id: 1, snapshots: %{}} end)

  @impl true
  def list_snapshots(puuid, opts \\ []) when is_binary(puuid) do
    since = Keyword.get(opts, :since)

    Agent.get(__MODULE__, fn state ->
      state.snapshots
      |> Map.values()
      |> Enum.filter(&(&1.puuid == puuid))
      |> Enum.filter(&(since == nil or DateTime.compare(&1.locked_at, since) != :lt))
      |> Enum.sort_by(&{DateTime.to_unix(&1.locked_at, :microsecond), &1.id})
    end)
  end

  @impl true
  def put_snapshot(%Snapshot{id: nil} = snapshot) do
    Agent.get_and_update(__MODULE__, fn state ->
      saved = %{snapshot | id: state.next_id}

      {{:ok, saved},
       %{state | next_id: state.next_id + 1, snapshots: Map.put(state.snapshots, saved.id, saved)}}
    end)
  end

  def put_snapshot(%Snapshot{id: id, puuid: puuid} = snapshot) when is_integer(id) do
    Agent.get_and_update(__MODULE__, fn state ->
      case Map.get(state.snapshots, id) do
        %Snapshot{puuid: ^puuid} ->
          {{:ok, snapshot}, %{state | snapshots: Map.put(state.snapshots, id, snapshot)}}

        _other ->
          {{:error, :not_found}, state}
      end
    end)
  end
end
