defmodule ElixirLolCode.Adapters.MetaStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.MetaStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  """
  @behaviour ElixirLolCode.Ports.MetaStore

  use Agent

  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Increment, MatchupStat}

  @empty %{seen: %{}, champion_stats: %{}, matchup_stats: %{}, build_stats: %{}}

  def start_link(_opts \\ []), do: Agent.start_link(fn -> @empty end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> @empty end)

  @impl true
  def ingest(%Increment{match_id: match_id} = increment) do
    Agent.get_and_update(__MODULE__, fn state ->
      if Map.has_key?(state.seen, match_id) do
        {:duplicate, state}
      else
        state =
          state
          |> put_in([:seen, match_id], {increment.patch, increment.tier})
          |> add(:champion_stats, increment.champion_stats, &champion_key/1)
          |> add(:matchup_stats, increment.matchups, &matchup_key/1)
          |> add(:build_stats, increment.builds, &build_key/1)

        {:ok, state}
      end
    end)
  end

  @impl true
  def seen_match_ids(ids) do
    seen = Agent.get(__MODULE__, & &1.seen)
    ids |> Enum.filter(&Map.has_key?(seen, &1)) |> MapSet.new()
  end

  @impl true
  def patch_summary do
    __MODULE__
    |> Agent.get(&Map.values(&1.seen))
    |> Enum.frequencies()
    |> Enum.map(fn {{patch, tier}, games} -> %{patch: patch, tier: tier, games: games} end)
  end

  @impl true
  def champion_stats(filter), do: read(:champion_stats, filter)

  @impl true
  def matchup_stats(filter), do: read(:matchup_stats, filter)

  @impl true
  def build_stats(filter), do: read(:build_stats, filter)

  @impl true
  def delete_patches(patches) do
    Agent.get_and_update(__MODULE__, fn state ->
      {gone, kept} = Map.split_with(state.seen, fn {_id, {patch, _tier}} -> patch in patches end)
      drop = &Map.reject(&1, fn {_key, row} -> row.patch in patches end)

      state = %{
        state
        | seen: kept,
          champion_stats: drop.(state.champion_stats),
          matchup_stats: drop.(state.matchup_stats),
          build_stats: drop.(state.build_stats)
      }

      {{:ok, map_size(gone)}, state}
    end)
  end

  @impl true
  def storage do
    Agent.get(__MODULE__, fn state ->
      %{
        db_bytes: 0,
        rows: %{
          seen_matches: map_size(state.seen),
          champion_stats: map_size(state.champion_stats),
          matchup_stats: map_size(state.matchup_stats),
          build_stats: map_size(state.build_stats)
        }
      }
    end)
  end

  # -- intern ---------------------------------------------------------------

  defp champion_key(%ChampionStat{} = r), do: {r.patch, r.tier, r.champion, r.role}
  defp matchup_key(%MatchupStat{} = r), do: {r.patch, r.tier, r.champion, r.role, r.opponent}

  defp build_key(%BuildStat{} = r),
    do: {r.patch, r.tier, r.champion, r.role, r.kind, r.opponent, r.key}

  @dimensions [:__struct__, :patch, :tier, :champion, :role, :opponent, :kind, :key]

  defp add(state, table, rows, key_fun) do
    update_in(state, [table], fn existing ->
      Enum.reduce(rows, existing, fn row, acc ->
        Map.update(acc, key_fun.(row), row, &sum(&1, row))
      end)
    end)
  end

  defp sum(acc, row) do
    row
    |> Map.from_struct()
    |> Map.drop(@dimensions)
    |> Enum.reduce(acc, fn {field, value}, acc -> Map.update!(acc, field, &(&1 + value)) end)
  end

  @filters [:patches, :tiers, :champion, :role, :opponent, :kind]

  defp read(table, filter) do
    filter = Keyword.take(filter, @filters)

    __MODULE__
    |> Agent.get(&Map.values(Map.fetch!(&1, table)))
    |> Enum.filter(fn row -> Enum.all?(filter, &match_filter?(row, &1)) end)
  end

  defp match_filter?(row, {:patches, patches}), do: row.patch in patches
  defp match_filter?(row, {:tiers, tiers}), do: row.tier in tiers
  defp match_filter?(row, {field, value}), do: Map.get(row, field) == value
end
