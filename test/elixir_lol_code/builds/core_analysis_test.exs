defmodule ElixirLolCode.Builds.CoreAnalysisTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Adapters.GameDataFake
  alias ElixirLolCode.Builds.{Analysis, Core, PlayerBuild}
  alias ElixirLolCode.Insights.Row
  alias ElixirLolCode.StaticData.Core, as: StaticCore

  setup_all do
    {:ok, items} = GameDataFake.items("16.24.1")
    {:ok, runes} = GameDataFake.runes("16.24.1")
    {:ok, spells} = GameDataFake.summoner_spells("16.24.1")

    %{
      catalogs: [
        items: StaticCore.items_from_item_json(items),
        runes: StaticCore.runes_from_json(runes),
        spells: StaticCore.spells_from_json(spells)
      ]
    }
  end

  @ahri_purchases [1056, 2003, 1058, 3020, 4645, 1058, 3157, 3089]

  defp build(n, attrs) do
    struct!(
      %PlayerBuild{
        match_id: "EUW1_#{n}",
        puuid: "PUUID-ME",
        champion_name: "Ahri",
        opponent_champion_name: "Zed",
        win: true,
        patch: "16.24",
        keystone: 8112,
        primary_style: 8100,
        secondary_style: 8200,
        summoner_spells: [4, 14],
        item_purchases: @ahri_purchases,
        skill_order: ~w(Q W E Q Q R Q E Q E R E E)
      },
      attrs
    )
  end

  describe "champions/1 and opponents/2" do
    test "count games per own champion and per lane opponent" do
      builds = [
        build(1, []),
        build(2, opponent_champion_name: "Lux"),
        build(3, []),
        build(4, champion_name: "Lux", opponent_champion_name: "Ahri"),
        build(5, opponent_champion_name: nil)
      ]

      assert Core.champions(builds) == [{"Ahri", 4}, {"Lux", 1}]
      assert Core.opponents(builds, "Ahri") == [{"Zed", 2}, {"Lux", 1}]
      assert Core.opponents(builds, "Lux") == [{"Ahri", 1}]
      assert Core.opponents(builds, "Zed") == []
    end
  end

  describe "ddragon_version/2" do
    test "uses the newest patch of the builds" do
      builds = [build(1, patch: "16.9"), build(2, patch: "16.24"), build(3, patch: "15.1")]
      assert Core.ddragon_version(builds, "1.0.0") == "16.24.1"
    end

    test "falls back without usable patches" do
      assert Core.ddragon_version([], "16.1.1") == "16.1.1"
      assert Core.ddragon_version([build(1, patch: nil), build(2, patch: "x")], "a") == "a"
    end
  end

  describe "finished_items/2" do
    test "keeps finished items in purchase order, each once", %{catalogs: catalogs} do
      assert Core.finished_items(build(1, []), catalogs[:items]) == [4645, 3157, 3089]

      assert Core.finished_items(build(1, item_purchases: [3157, 3157, 6655]), catalogs[:items]) ==
               [3157, 6655]
    end

    test "without catalog or purchases nothing is finished", %{catalogs: catalogs} do
      assert Core.finished_items(build(1, []), %{}) == []
      assert Core.finished_items(build(1, item_purchases: []), catalogs[:items]) == []
    end

    test "non-purchasable items are not finished", %{catalogs: catalogs} do
      assert Core.finished_items(build(1, item_purchases: [3870, 6655]), catalogs[:items]) ==
               [6655]
    end
  end

  describe "analysis/3" do
    setup %{catalogs: catalogs} do
      builds = [
        build(1, []),
        build(2, win: false),
        build(3,
          item_purchases: [6655, 3020, 3157, 4645],
          summoner_spells: [14, 4],
          win: false
        ),
        build(4,
          opponent_champion_name: "Lux",
          keystone: 8229,
          primary_style: 8200,
          secondary_style: 8300,
          summoner_spells: [4, 12],
          skill_order: ~w(Q E W Q Q R Q W Q W R W W)
        ),
        # ohne Timeline: zählt für Runen/Zauber, nicht für Items/Skills
        build(5, item_purchases: [], skill_order: [], win: false),
        build(6, champion_name: "Lux")
      ]

      %{builds: builds, opts: catalogs}
    end

    test "summarizes all games of the champion", %{builds: builds, opts: opts} do
      assert %Analysis{
               champion: "Ahri",
               opponent: nil,
               games: 5,
               wins: 2,
               losses: 3,
               win_rate: 40.0,
               timeline_games: 4
             } = Core.analysis(builds, "Ahri", opts)
    end

    test "item cores are the first three finished items", %{builds: builds, opts: opts} do
      analysis = Core.analysis(builds, "Ahri", opts)

      assert [
               %Row{
                 key: [4645, 3157, 3089],
                 label: "Schattenflamme → Zhonyas Stundenglas → Rabadons Todeshaube",
                 games: 3,
                 wins: 2,
                 losses: 1,
                 win_rate: 66.7,
                 low_sample: false
               } = top,
               %Row{key: [6655, 3157, 4645], games: 1, low_sample: true}
             ] = analysis.item_cores

      assert top.confidence > 0.0 and top.confidence < top.win_rate

      assert [%Row{key: 4645, label: "Schattenflamme", games: 3}, %Row{key: 6655, games: 1}] =
               analysis.first_items
    end

    test "games with fewer than three finished items have no core", %{opts: opts} do
      builds = [build(1, item_purchases: [1056, 4645, 3157])]
      analysis = Core.analysis(builds, "Ahri", opts)

      assert analysis.item_cores == []
      assert [%Row{key: 4645}] = analysis.first_items
    end

    test "runes, spells and skill orders", %{builds: builds, opts: opts} do
      analysis = Core.analysis(builds, "Ahri", opts)

      assert %{
               8112 => %Row{label: "Elektrokution", games: 4, wins: 1},
               8229 => %Row{label: "Arkaner Komet", games: 1, wins: 1}
             } = by_key(analysis.keystones)

      assert %{
               {8100, 8200} => %Row{label: "Herrschaft + Zauberei", games: 4},
               {8200, 8300} => %Row{label: "Zauberei + Inspiration", games: 1}
             } = by_key(analysis.rune_trees)

      # D/F-Belegung egal: [14, 4] und [4, 14] sind dieselbe Kombi.
      assert %{
               [4, 14] => %Row{label: "Blitz + Entzünden", games: 4},
               [4, 12] => %Row{label: "Blitz + Teleportation", games: 1}
             } = by_key(analysis.summoner_spells)

      assert %{
               ~w(Q E W) => %Row{label: "Q > E > W", games: 3},
               ~w(Q W E) => %Row{label: "Q > W > E", games: 1}
             } = by_key(analysis.skill_orders)

      assert map_size(by_key(analysis.skill_orders)) == 2
    end

    test "filters on the lane opponent", %{builds: builds, opts: opts} do
      analysis = Core.analysis(builds, "Ahri", Keyword.put(opts, :opponent, "Lux"))

      assert %Analysis{opponent: "Lux", games: 1, wins: 1} = analysis
      assert [%Row{key: 8229}] = analysis.keystones

      assert Core.analysis(builds, "Ahri", Keyword.put(opts, :opponent, "")).games == 5
    end

    test "rows are sorted by cautious win rate, then games", %{opts: opts} do
      builds =
        for(n <- 1..4, do: build(n, keystone: 8112)) ++
          [build(10, keystone: 8229), build(11, keystone: 8229, win: false)]

      assert [8112, 8229] ==
               builds |> Core.analysis("Ahri", opts) |> Map.fetch!(:keystones) |> keys()
    end

    test "min_games controls low_sample", %{builds: builds, opts: opts} do
      [top | _] = Core.analysis(builds, "Ahri", Keyword.put(opts, :min_games, 5)).keystones
      assert top.low_sample
    end

    test "falls back to ids without catalogs and to empty items", %{builds: builds} do
      analysis = Core.analysis(builds, "Ahri")

      assert analysis.item_cores == []
      assert analysis.first_items == []
      assert %{8112 => %Row{label: "Rune 8112"}} = by_key(analysis.keystones)
      assert %{{8100, 8200} => %Row{label: "Rune 8100 + Rune 8200"}} = by_key(analysis.rune_trees)
      assert %{[4, 14] => %Row{label: "Zauber 4 + Zauber 14"}} = by_key(analysis.summoner_spells)
    end

    test "unknown champion gives an empty analysis", %{builds: builds, opts: opts} do
      assert %Analysis{games: 0, win_rate: +0.0, keystones: [], item_cores: []} =
               Core.analysis(builds, "Zed", opts)
    end
  end

  defp keys(rows), do: Enum.map(rows, & &1.key)
  defp by_key(rows), do: Map.new(rows, &{&1.key, &1})
end
