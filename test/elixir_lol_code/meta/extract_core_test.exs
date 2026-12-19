defmodule ElixirLolCode.Meta.Extract.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Adapters.GameDataFake
  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Increment, MatchupStat}
  alias ElixirLolCode.Meta.Extract.Core
  alias ElixirLolCode.MetaFixtures
  alias ElixirLolCode.StaticData.Core, as: StaticCore

  @fixtures Path.expand("../../support/fixtures/riot", __DIR__)

  defp riot_fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()

  defp items do
    {:ok, raw} = GameDataFake.items("16.24.1")
    StaticCore.items_from_item_json(raw)
  end

  defp full_increment(match_opts \\ []) do
    timeline = MetaFixtures.timeline()
    {:ok, increment} = Core.increment(MetaFixtures.match(match_opts), timeline, "GOLD", items())
    increment
  end

  defp builds(increment, champion, kind, opponent \\ "") do
    for %BuildStat{champion: ^champion, kind: ^kind, opponent: ^opponent} = b <-
          increment.builds,
        do: b.key
  end

  describe "check/1" do
    test "accepts ranked solo/duo with a readable patch" do
      assert Core.check(MetaFixtures.match()) == {:ok, "16.24"}
    end

    test "skips other queues, remakes, unreadable patches and garbage" do
      assert Core.check(MetaFixtures.match(queue_id: 440)) == {:skipped, :wrong_queue}
      assert Core.check(MetaFixtures.match(remake: true)) == {:skipped, :remake}
      assert Core.check(MetaFixtures.match(game_version: "x")) == {:skipped, :no_patch}
      assert Core.check(%{"info" => %{}}) == {:skipped, :invalid_match}
      assert Core.check(nil) == {:skipped, :invalid_match}
    end
  end

  test "ddragon_version/2 derives the Data Dragon version from the patch" do
    assert Core.ddragon_version(MetaFixtures.match(), "1.1.1") == "16.24.1"
    assert Core.ddragon_version(MetaFixtures.match(game_version: "?"), "1.1.1") == "1.1.1"
    assert Core.ddragon_version(%{}, "1.1.1") == "1.1.1"
  end

  describe "increment/4 for a full 10-player game" do
    test "carries match id, patch and tier" do
      assert %Increment{match_id: "EUW1_9000000001", patch: "16.24", tier: "GOLD"} =
               full_increment()
    end

    test "one champion row per participant with wins, K/D/A and damage shares" do
      increment = full_increment()
      assert length(increment.champion_stats) == 10

      assert Enum.all?(increment.champion_stats, &(&1.patch == "16.24" and &1.tier == "GOLD"))

      ahri = Enum.find(increment.champion_stats, &(&1.champion == "Ahri"))

      assert %ChampionStat{role: "MIDDLE", games: 1, wins: 1, kills: 3, deaths: 7, assists: 6} =
               ahri

      assert_in_delta ahri.physical_share, 0.3, 1.0e-9
      assert_in_delta ahri.magic_share, 0.7, 1.0e-9
      assert ahri.true_share == 0.0

      zed = Enum.find(increment.champion_stats, &(&1.champion == "Zed"))
      assert %ChampionStat{wins: 0, kills: 8} = zed

      # Morgana hat keinen Schaden → Anteile 0
      morgana = Enum.find(increment.champion_stats, &(&1.champion == "Morgana"))
      assert {morgana.physical_share, morgana.magic_share, morgana.true_share} == {0.0, 0.0, 0.0}
    end

    test "both directions of every lane duel with diffs at 10 and 15" do
      increment = full_increment()
      assert length(increment.matchups) == 10

      ahri = Enum.find(increment.matchups, &(&1.champion == "Ahri"))
      zed = Enum.find(increment.matchups, &(&1.champion == "Zed"))

      assert ahri == %MatchupStat{
               patch: "16.24",
               tier: "GOLD",
               champion: "Ahri",
               role: "MIDDLE",
               opponent: "Zed",
               games: 1,
               wins: 1,
               timeline_games_10: 1,
               timeline_games_15: 1,
               gold_diff_10: -5000,
               gold_diff_15: -7500,
               cs_diff_10: -50,
               cs_diff_15: -75,
               xp_diff_10: -500,
               xp_diff_15: -750
             }

      assert %MatchupStat{
               opponent: "Ahri",
               wins: 0,
               gold_diff_10: 5000,
               gold_diff_15: 7500,
               cs_diff_10: 50,
               xp_diff_15: 750
             } = zed

      pairs = MapSet.new(increment.matchups, &{&1.champion, &1.opponent})
      assert MapSet.member?(pairs, {"Garen", "Chogath"})
      assert MapSet.member?(pairs, {"Chogath", "Garen"})
      assert MapSet.member?(pairs, {"Thresh", "Morgana"})
    end

    test "a game shorter than 15 minutes only counts the 10-minute diffs" do
      ahri = Enum.find(full_increment(duration: 840).matchups, &(&1.champion == "Ahri"))
      assert %MatchupStat{timeline_games_10: 1, timeline_games_15: 0} = ahri
    end

    test "builds: core, first item, keystone, spells and skill order" do
      increment = full_increment()

      assert builds(increment, "Ahri", :core) == ["3089-3157-4645"]
      assert builds(increment, "Ahri", :first_item) == ["3089"]
      assert builds(increment, "Ahri", :keystone) == ["8112"]
      assert builds(increment, "Ahri", :spells) == ["4-14"]
      assert builds(increment, "Ahri", :skill_order) == ["Q>E>W"]

      # Matchup-spezifisch nur Core und Keystone
      assert builds(increment, "Ahri", :core, "Zed") == ["3089-3157-4645"]
      assert builds(increment, "Ahri", :keystone, "Zed") == ["8112"]
      assert builds(increment, "Ahri", :spells, "Zed") == []
      assert builds(increment, "Ahri", :first_item, "Zed") == []

      # Zed hat nur ein fertiges Item: Core mit bis zu 3 Items
      assert builds(increment, "Zed", :core) == ["3089"]
      assert builds(increment, "Zed", :core, "Ahri") == ["3089"]
      assert builds(increment, "Zed", :keystone, "Ahri") == ["8010"]
      assert builds(increment, "Zed", :skill_order) == []

      # Ohne fertiges Item keine Item-Zeilen
      assert builds(increment, "Garen", :core) == []
      assert builds(increment, "Garen", :first_item) == []
      assert builds(increment, "LeeSin", :spells) == ["4-11"]

      assert Enum.all?(increment.builds, &(&1.games == 1 and &1.patch == "16.24"))

      ahri_rows = Enum.filter(increment.builds, &(&1.champion == "Ahri"))
      assert Enum.all?(ahri_rows, &(&1.wins == 1 and &1.role == "MIDDLE"))
      assert Enum.all?(Enum.filter(increment.builds, &(&1.champion == "Zed")), &(&1.wins == 0))
    end

    test "row keys are unique within an increment" do
      increment = full_increment()

      assert unique?(increment.champion_stats, &{&1.champion, &1.role})
      assert unique?(increment.matchups, &{&1.champion, &1.role, &1.opponent})
      assert unique?(increment.builds, &{&1.champion, &1.role, &1.kind, &1.opponent, &1.key})
    end

    test "without timeline: no diffs, only keystone and spell builds" do
      {:ok, increment} = Core.increment(MetaFixtures.match(), nil, "SILVER", items())

      assert length(increment.champion_stats) == 10
      assert length(increment.matchups) == 10
      assert Enum.all?(increment.matchups, &(&1.timeline_games_10 == 0 and &1.gold_diff_10 == 0))

      assert increment.builds |> Enum.map(& &1.kind) |> Enum.uniq() |> Enum.sort() == [
               :keystone,
               :spells
             ]

      assert length(increment.builds) == 10 * 2 + 10
      assert Enum.all?(increment.builds, &(&1.tier == "SILVER"))
    end

    test "without item data there are no item rows, skills and runes stay" do
      {:ok, increment} =
        Core.increment(MetaFixtures.match(), MetaFixtures.timeline(), "GOLD", %{})

      kinds = increment.builds |> Enum.map(& &1.kind) |> Enum.uniq() |> Enum.sort()
      assert kinds == [:keystone, :skill_order, :spells]
    end

    test "participants without a valid position are left out" do
      increment = full_increment(positions: %{3 => "", 8 => "Invalid"})

      refute Enum.any?(increment.champion_stats, &(&1.champion in ["Ahri", "Zed"]))
      refute Enum.any?(increment.matchups, &(&1.champion in ["Ahri", "Zed"]))
      refute Enum.any?(increment.builds, &(&1.champion in ["Ahri", "Zed"]))
      assert length(increment.champion_stats) == 8
    end

    test "two players of one team on the same position have no lane opponent" do
      # Garen (P1) spielt ebenfalls MIDDLE → Mitte hat keinen eindeutigen Gegner.
      increment = full_increment(positions: %{1 => "MIDDLE"})

      # Ahri sieht nur Zed auf MIDDLE, Zed aber Ahri und Garen → kein Duell, auch nicht einseitig
      refute Enum.any?(increment.matchups, &(&1.role == "MIDDLE"))
      refute Enum.any?(increment.matchups, &(&1.champion == "Chogath"))
      assert builds(increment, "Ahri", :core, "Zed") == []
      assert builds(increment, "Ahri", :core) == ["3089-3157-4645"]
    end
  end

  describe "increment/4 skips" do
    test "other queues, remakes and unreadable patches" do
      timeline = MetaFixtures.timeline()

      assert Core.increment(MetaFixtures.match(queue_id: 440), timeline, "GOLD", items()) ==
               {:skipped, :wrong_queue}

      assert Core.increment(MetaFixtures.match(remake: true), timeline, "GOLD", items()) ==
               {:skipped, :remake}

      assert Core.increment(MetaFixtures.match(game_version: ""), timeline, "GOLD", items()) ==
               {:skipped, :no_patch}

      assert Core.increment(%{"foo" => 1}, timeline, "GOLD", items()) ==
               {:skipped, :invalid_match}
    end

    test "the flex game from the riot fixtures" do
      raw = riot_fixture("match_EUW1_7000000003.json")
      assert Core.increment(raw, nil, "GOLD", items()) == {:skipped, :wrong_queue}
    end
  end

  describe "increment/4 with the riot fixtures (two participants)" do
    test "match 1: Ahri vs. Zed in both directions, builds as in Builds.Core" do
      raw = riot_fixture("match_EUW1_7000000001.json")
      timeline = riot_fixture("timeline_EUW1_7000000001.json")

      assert {:ok, increment} = Core.increment(raw, timeline, "GOLD", items())
      assert increment.match_id == "EUW1_7000000001"
      assert increment.patch == "16.24"

      assert [
               %ChampionStat{champion: "Ahri", wins: 1, kills: 8},
               %ChampionStat{champion: "Zed", wins: 0}
             ] = Enum.sort_by(increment.champion_stats, & &1.champion)

      [ahri, zed] = Enum.sort_by(increment.matchups, & &1.champion)
      assert {ahri.opponent, zed.opponent} == {"Zed", "Ahri"}
      assert ahri.timeline_games_10 == 1 and ahri.timeline_games_15 == 1
      assert ahri.gold_diff_10 == -zed.gold_diff_10
      assert ahri.cs_diff_15 == -zed.cs_diff_15
      assert ahri.xp_diff_15 == -zed.xp_diff_15

      # Builds.Core-Fixture: Käufe 1056, 2003, 1058, 3020, 4645, 1058, 3157, 3089
      assert builds(increment, "Ahri", :core) == ["4645-3157-3089"]
      assert builds(increment, "Ahri", :first_item) == ["4645"]
      assert builds(increment, "Ahri", :skill_order) == ["Q>E>W"]
      assert builds(increment, "Ahri", :spells) == ["4-14"]
      assert builds(increment, "Ahri", :keystone, "Zed") == ["8112"]
    end
  end

  defp unique?(rows, key_fun), do: length(rows) == rows |> Enum.uniq_by(key_fun) |> length()
end
