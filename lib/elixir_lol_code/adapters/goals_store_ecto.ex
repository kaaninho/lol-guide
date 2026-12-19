defmodule ElixirLolCode.Adapters.GoalsStoreEcto do
  @moduledoc """
  SQLite-Adapter für `ElixirLolCode.Ports.GoalsStore` (Tabelle `goals`). Nur Übersetzung:
  Zieltyp als Text (unbekannte Typen werden beim Lesen übersprungen), Zeitpunkte in µs.
  """
  @behaviour ElixirLolCode.Ports.GoalsStore

  import Ecto.Query

  alias ElixirLolCode.Adapters.GoalsStoreEcto.GoalRow
  alias ElixirLolCode.Goals.{Core, Goal}
  alias ElixirLolCode.Repo

  @fields [:target, :champion_name, :role, :archived, :retroactive]

  @impl true
  def list_goals(puuid, opts \\ []) do
    query = from(g in GoalRow, where: g.puuid == ^puuid, order_by: [asc: g.created_at, asc: g.id])

    query =
      case Keyword.fetch(opts, :archived) do
        {:ok, archived} when is_boolean(archived) -> where(query, [g], g.archived == ^archived)
        _ -> query
      end

    query |> Repo.all() |> Enum.flat_map(&to_goal/1)
  end

  @impl true
  def get_goal(id) when is_integer(id) do
    case Repo.get(GoalRow, id) do
      nil -> nil
      row -> row |> to_goal() |> List.first()
    end
  end

  @impl true
  def create_goal(%Goal{} = goal) do
    %GoalRow{
      puuid: goal.puuid,
      kind: Atom.to_string(goal.kind),
      target: goal.target * 1.0,
      champion_name: goal.champion_name,
      role: goal.role,
      archived: goal.archived,
      retroactive: goal.retroactive,
      created_at: to_usec(goal.created_at || DateTime.utc_now())
    }
    |> Repo.insert()
    |> case do
      {:ok, row} -> {:ok, row |> to_goal() |> List.first()}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def update_goal(id, changes) when is_integer(id) and is_map(changes) do
    case Repo.get(GoalRow, id) do
      nil ->
        {:error, :not_found}

      row ->
        changes =
          changes
          |> Map.take(@fields)
          |> Map.update(:target, nil, &(&1 && &1 * 1.0))
          |> Enum.reject(fn {key, value} -> key == :target and is_nil(value) end)
          |> Map.new()

        row
        |> Ecto.Changeset.change(changes)
        |> Repo.update!()
        |> to_goal()
        |> case do
          [goal] -> {:ok, goal}
          [] -> {:error, :not_found}
        end
    end
  end

  @impl true
  def delete_goal(id) when is_integer(id) do
    Repo.delete_all(from(g in GoalRow, where: g.id == ^id))
    :ok
  end

  defp to_goal(%GoalRow{} = row) do
    case Core.parse_kind(row.kind) do
      nil ->
        []

      kind ->
        [
          %Goal{
            id: row.id,
            puuid: row.puuid,
            kind: kind,
            target: row.target,
            champion_name: row.champion_name,
            role: row.role,
            archived: row.archived,
            retroactive: row.retroactive,
            created_at: row.created_at
          }
        ]
    end
  end

  defp to_usec(%DateTime{} = dt), do: DateTime.truncate(dt, :microsecond) |> pad_usec()

  # utc_datetime_usec verlangt Mikrosekunden-Genauigkeit (auch bei ganzen Sekunden).
  defp pad_usec(%DateTime{microsecond: {value, _precision}} = dt),
    do: %{dt | microsecond: {value, 6}}
end
