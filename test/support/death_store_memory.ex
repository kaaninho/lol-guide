defmodule ElixirLolCode.Adapters.DeathStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.DeathStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  """
  @behaviour ElixirLolCode.Ports.DeathStore

  use Agent

  alias ElixirLolCode.Deaths.GameDeaths

  @empty %{games: %{}, skipped: MapSet.new()}

  def start_link(_opts \\ []), do: Agent.start_link(fn -> @empty end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> @empty end)

  @impl true
  def processed_match_ids(puuid) do
    Agent.get(__MODULE__, fn state ->
      derived = for {{^puuid, id}, _} <- state.games, do: id
      skipped = for {^puuid, id} <- state.skipped, do: id
      MapSet.new(derived ++ skipped)
    end)
  end

  @impl true
  def store_game_deaths(puuid, game_deaths, skipped_match_ids) do
    Agent.update(__MODULE__, fn state ->
      games =
        Enum.reduce(game_deaths, state.games, fn %GameDeaths{} = game, acc ->
          if MapSet.member?(state.skipped, {game.puuid, game.match_id}),
            do: acc,
            else: Map.put_new(acc, {game.puuid, game.match_id}, game)
        end)

      skipped =
        skipped_match_ids
        |> Enum.reject(&Map.has_key?(games, {puuid, &1}))
        |> Enum.reduce(state.skipped, &MapSet.put(&2, {puuid, &1}))

      %{state | games: games, skipped: skipped}
    end)
  end

  @impl true
  def game_deaths(puuid, opts \\ []) do
    match_ids = Keyword.get(opts, :match_ids)

    __MODULE__
    |> Agent.get(&Map.values(&1.games))
    |> Enum.filter(&(&1.puuid == puuid and (is_nil(match_ids) or &1.match_id in match_ids)))
    |> Enum.map(&%{&1 | deaths: Enum.sort_by(&1.deaths, fn d -> d.at_ms end)})
    |> Enum.sort_by(& &1.match_id, :desc)
  end
end
