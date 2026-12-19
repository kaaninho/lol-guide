defmodule ElixirLolCode.DeathsTest do
  # Globale Memory-Stores → nicht async.
  use ExUnit.Case, async: false

  import ElixirLolCode.DeathsFixtures

  alias ElixirLolCode.Adapters.{DeathStoreMemory, MatchStoreMemory}
  alias ElixirLolCode.Deaths
  alias ElixirLolCode.Deaths.Analysis
  alias ElixirLolCode.Insights.Filter

  setup do
    MatchStoreMemory.reset()
    DeathStoreMemory.reset()
    :ok
  end

  test "derive_missing/2 derives once, skips remakes and games without timeline" do
    store_death_game("EUW1_1", [{300_000, {5000, 9800}}, {1_000_000, {6000, 6000}}])
    store_death_game("EUW1_2", [])
    store_death_game("EUW1_3", [], timeline: false)
    store_death_game("EUW1_4", [{60_000, {1, 1}}], remake: true)

    assert {:ok, %{derived: 2, skipped: 2}} = Deaths.derive_missing("PUUID-ME")
    assert {:ok, %{derived: 0, skipped: 0}} = Deaths.derive_missing("PUUID-ME")

    assert DeathStoreMemory.processed_match_ids("PUUID-ME") ==
             MapSet.new(~w(EUW1_1 EUW1_2 EUW1_3 EUW1_4))
  end

  test "load/2 returns the derived games by match id, also with given games" do
    game = store_death_game("EUW1_1", [{300_000, {5000, 9800}}])
    store_death_game("EUW1_2", [{300_000, {5000, 9800}}])

    assert {:ok, %{"EUW1_1" => %{deaths: [%{at_ms: 300_000}]}} = loaded} =
             Deaths.load("PUUID-ME", [game])

    assert map_size(loaded) == 1
    assert {:ok, loaded} = Deaths.load("PUUID-ME")
    assert Map.keys(loaded) |> Enum.sort() == ["EUW1_1", "EUW1_2"]
  end

  test "analyze/3 applies the global filters" do
    ahri = store_death_game("EUW1_1", [{300_000, {5000, 9800}}, {400_000, {5000, 9800}}])

    lux =
      store_death_game("EUW1_2", [{300_000, {6000, 6000}}],
        champion_name: "Lux",
        team_position: "UTILITY"
      )

    {:ok, game_deaths} = Deaths.load("PUUID-ME")

    assert %Analysis{games: 2, deaths_total: 3} =
             Deaths.analyze([ahri, lux], game_deaths, %Filter{})

    assert %Analysis{games: 1, deaths_total: 1, by_area: [%{key: :own_mid}]} =
             Deaths.analyze([ahri, lux], game_deaths, %Filter{champion: "Lux"})

    assert %Analysis{games: 1, deaths_total: 2} =
             Deaths.analyze([ahri, lux], game_deaths, %Filter{role: "MIDDLE"})
  end

  describe "game/2" do
    test "derives a single game on demand and stores it" do
      store_death_game("EUW1_1", [{905_000, {6000, 6000}}, {290_000, {5000, 9800}}])

      assert {:ok, [%{minute: 4, area: :river}, %{minute: 15, area: :own_mid}]} =
               Deaths.game("PUUID-ME", "EUW1_1")

      assert DeathStoreMemory.processed_match_ids("PUUID-ME") == MapSet.new(["EUW1_1"])
      assert {:ok, [_, _]} = Deaths.game("PUUID-ME", "EUW1_1")
    end

    test "errors for unknown games and games without timeline" do
      store_death_game("EUW1_1", [], timeline: false)

      assert Deaths.game("PUUID-ME", "EUW1_1") == {:error, :no_timeline}
      assert Deaths.game("PUUID-ME", "EUW1_X") == {:error, :not_found}
    end
  end
end
