defmodule ElixirLolCode.Adapters.BuildStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.BuildStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  """
  @behaviour ElixirLolCode.Ports.BuildStore

  use Agent

  alias ElixirLolCode.Builds.PlayerBuild

  def start_link(_opts \\ []), do: Agent.start_link(fn -> %{} end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> %{} end)

  @impl true
  def derived_match_ids(puuid) do
    __MODULE__
    |> Agent.get(&Map.keys/1)
    |> Enum.filter(fn {_match_id, owner} -> owner == puuid end)
    |> MapSet.new(fn {match_id, _owner} -> match_id end)
  end

  @impl true
  def store_builds(builds) do
    Agent.update(__MODULE__, fn state ->
      Enum.reduce(builds, state, fn %PlayerBuild{} = build, acc ->
        Map.put(acc, {build.match_id, build.puuid}, normalize(build))
      end)
    end)
  end

  @impl true
  def builds(puuid, opts \\ []) do
    champion = Keyword.get(opts, :champion_name)

    __MODULE__
    |> Agent.get(&Map.values/1)
    |> Enum.filter(&(&1.puuid == puuid and (is_nil(champion) or &1.champion_name == champion)))
    |> Enum.sort_by(&sort_key/1, :desc)
  end

  # Wie BuildStoreEcto: Listen nie nil, Zeit in Millisekunden.
  defp normalize(build) do
    %{
      build
      | items: build.items || [],
        item_purchases: build.item_purchases || [],
        summoner_spells: build.summoner_spells || [],
        skill_order: build.skill_order || [],
        ended_at: to_ms(build.ended_at)
    }
  end

  defp to_ms(nil), do: nil

  defp to_ms(%DateTime{microsecond: {us, _}} = dt),
    do: %{dt | microsecond: {us - rem(us, 1000), 3}}

  # ended_at absteigend (nil zuletzt), bei Gleichstand match_id absteigend.
  defp sort_key(%PlayerBuild{ended_at: nil} = build), do: {0, build.match_id}

  defp sort_key(%PlayerBuild{ended_at: ended_at} = build),
    do: {DateTime.to_unix(ended_at, :millisecond), build.match_id}
end
