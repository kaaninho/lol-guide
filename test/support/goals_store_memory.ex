defmodule ElixirLolCode.Adapters.GoalsStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.GoalsStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  """
  @behaviour ElixirLolCode.Ports.GoalsStore

  use Agent

  alias ElixirLolCode.Goals.Goal

  @fields [:target, :champion_name, :role, :archived, :retroactive]
  @empty %{next_id: 1, goals: %{}}

  def start_link(_opts \\ []), do: Agent.start_link(fn -> @empty end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> @empty end)

  @impl true
  def list_goals(puuid, opts \\ []) do
    archived = Keyword.get(opts, :archived)

    __MODULE__
    |> Agent.get(&Map.values(&1.goals))
    |> Enum.filter(&(&1.puuid == puuid and (is_nil(archived) or &1.archived == archived)))
    |> Enum.sort_by(&{DateTime.to_unix(&1.created_at, :microsecond), &1.id})
  end

  @impl true
  def get_goal(id), do: Agent.get(__MODULE__, &Map.get(&1.goals, id))

  @impl true
  def create_goal(%Goal{} = goal) do
    Agent.get_and_update(__MODULE__, fn state ->
      goal = %{
        goal
        | id: state.next_id,
          target: goal.target * 1.0,
          created_at: goal.created_at || DateTime.utc_now()
      }

      {{:ok, goal},
       %{state | next_id: state.next_id + 1, goals: Map.put(state.goals, goal.id, goal)}}
    end)
  end

  @impl true
  def update_goal(id, changes) do
    Agent.get_and_update(__MODULE__, fn state ->
      case Map.get(state.goals, id) do
        nil ->
          {{:error, :not_found}, state}

        goal ->
          changes =
            changes
            |> Map.take(@fields)
            |> Enum.reject(fn {key, value} -> key == :target and is_nil(value) end)
            |> Map.new(fn
              {:target, value} -> {:target, value * 1.0}
              pair -> pair
            end)

          goal = struct!(goal, changes)
          {{:ok, goal}, put_in(state.goals[id], goal)}
      end
    end)
  end

  @impl true
  def delete_goal(id) do
    Agent.update(__MODULE__, fn state -> %{state | goals: Map.delete(state.goals, id)} end)
  end
end
