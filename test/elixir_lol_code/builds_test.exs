defmodule ElixirLolCode.BuildsTest do
  # Globale Memory-Adapter und StaticData-Cache → nicht async.
  use ExUnit.Case, async: false

  import ElixirLolCode.InsightsUiFixtures, only: [player_game: 2]

  alias ElixirLolCode.Adapters.{BuildStoreMemory, MatchStoreMemory}
  alias ElixirLolCode.Builds
  alias ElixirLolCode.Builds.{Analysis, PlayerBuild}
  alias ElixirLolCode.Insights.Row
  alias ElixirLolCode.Matches.Core, as: MatchesCore
  alias ElixirLolCode.StaticData

  @fixtures Path.expand("../support/fixtures/riot", __DIR__)

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    StaticData.clear_cache()
    on_exit(&StaticData.clear_cache/0)
  end

  defp fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()

  defp store_fixture_match(n) do
    raw = fixture("match_EUW1_700000000#{n}.json")
    timeline = fixture("timeline_EUW1_700000000#{n}.json")
    {:ok, games} = MatchesCore.to_player_games(raw, timeline, "euw1")
    :ok = MatchStoreMemory.store_match(raw["metadata"]["matchId"], raw, timeline, games)
  end

  describe "derive_missing/1" do
    test "derives builds for stored matches once" do
      store_fixture_match(1)
      store_fixture_match(2)

      assert {:ok, 2} = Builds.derive_missing("PUUID-ME")

      assert MapSet.new(["EUW1_7000000001", "EUW1_7000000002"]) ==
               BuildStoreMemory.derived_match_ids("PUUID-ME")

      assert {:ok, 0} = Builds.derive_missing("PUUID-ME")
      # andere Spieler werden erst bei Bedarf abgeleitet
      assert BuildStoreMemory.derived_match_ids("PUUID-OTHER") == MapSet.new()
    end

    test "skips games without stored raw match and works in batches" do
      MatchStoreMemory.put_games(for n <- 1..30, do: player_game(n, []))
      store_fixture_match(1)

      assert {:ok, 1} = Builds.derive_missing("PUUID-ME")
      assert {:ok, 0} = Builds.derive_missing("PUUID-ME")
    end

    test "nothing to do without games" do
      assert {:ok, 0} = Builds.derive_missing("PUUID-ME")
    end
  end

  describe "champions/1, opponents/2 and analysis/3" do
    setup do
      store_fixture_match(1)
      store_fixture_match(2)
      {:ok, 2} = Builds.derive_missing("PUUID-ME")
      :ok
    end

    test "list own champions and lane opponents" do
      assert Builds.champions("PUUID-ME") == [{"Ahri", 2}]
      assert Builds.opponents("PUUID-ME", "Ahri") == [{"Syndra", 1}, {"Zed", 1}]
      assert Builds.opponents("PUUID-ME", "Lux") == []
    end

    test "analysis uses the static data of the newest patch" do
      assert %{analysis: %Analysis{} = analysis, static: static} =
               Builds.analysis("PUUID-ME", "Ahri")

      assert static.version == "16.24.1"
      assert %{3157 => %{finished: true}} = static.items
      assert %{4 => %{name: "Blitz"}} = static.spells

      assert %Analysis{champion: "Ahri", games: 2, wins: 1, timeline_games: 1} = analysis

      assert [%Row{key: [4645, 3157, 3089], games: 1, wins: 1}] = analysis.item_cores
      assert [%Row{key: [4, 14], label: "Blitz + Entzünden", games: 2}] = analysis.summoner_spells

      assert %{8112 => %Row{label: "Elektrokution"}} =
               Map.new(analysis.keystones, &{&1.key, &1})
    end

    test "analysis against one opponent" do
      %{analysis: analysis} = Builds.analysis("PUUID-ME", "Ahri", opponent: "Zed")
      assert %Analysis{opponent: "Zed", games: 1, wins: 1} = analysis
    end

    test "falls back to the configured version without patches" do
      BuildStoreMemory.store_builds([
        %PlayerBuild{match_id: "X", puuid: "PUUID-NEW", champion_name: "Lux", patch: nil}
      ])

      %{static: static} = Builds.analysis("PUUID-NEW", "Lux")
      assert static.version == Application.get_env(:elixir_lol_code, :ddragon_version)
    end
  end
end
