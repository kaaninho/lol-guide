defmodule ElixirLolCode.Adapters.LaneStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.LaneStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  """
  @behaviour ElixirLolCode.Ports.LaneStore

  use Agent

  alias ElixirLolCode.LaneDetails.LaneGame

  @empty %{games: %{}, skipped: MapSet.new()}

  def start_link(_opts \\ []), do: Agent.start_link(fn -> @empty end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> @empty end)

  @impl true
  def derived_match_ids(puuid) do
    Agent.get(__MODULE__, fn state ->
      derived = for {{^puuid, id}, _} <- state.games, do: id
      skipped = for {^puuid, id} <- state.skipped, do: id
      MapSet.new(derived ++ skipped)
    end)
  end

  @impl true
  def store_lane_games(puuid, lane_games, skipped_match_ids) do
    Agent.update(__MODULE__, fn state ->
      games =
        Enum.reduce(lane_games, state.games, fn %LaneGame{} = game, acc ->
          Map.put_new(acc, {game.puuid, game.match_id}, game)
        end)

      skipped = Enum.reduce(skipped_match_ids, state.skipped, &MapSet.put(&2, {puuid, &1}))
      %{state | games: games, skipped: skipped}
    end)
  end

  @impl true
  def lane_games(puuid, opts \\ []) do
    champion = Keyword.get(opts, :champion_name)

    __MODULE__
    |> Agent.get(&Map.values(&1.games))
    |> Enum.filter(&(&1.puuid == puuid and (is_nil(champion) or &1.champion_name == champion)))
    |> Enum.sort_by(&sort_key/1, :desc)
  end

  # Wie LaneStoreEcto: ended_at absteigend (nil zuletzt), bei Gleichstand match_id absteigend.
  defp sort_key(%LaneGame{ended_at: nil} = game), do: {0, game.match_id}

  defp sort_key(%LaneGame{ended_at: ended_at} = game),
    do: {DateTime.to_unix(ended_at, :millisecond), game.match_id}
end
