defmodule ElixirLolCode.MetaBoard.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.MetaBoardFixtures,
    only: [champion_stat: 3, matchup_stat: 4, build_stat: 5]

  alias ElixirLolCode.InsightsFactory
  alias ElixirLolCode.MetaBoard.{ChampionDetail, Core, TierList, TierRow}

  describe "filters" do
    test "parse_role defaults to MIDDLE" do
      assert Core.parse_role("TOP") == "TOP"
      assert Core.parse_role("ARAM") == "MIDDLE"
      assert Core.parse_role(nil) == "MIDDLE"
    end

    test "parse_tiers: single tier or both" do
      assert Core.parse_tiers("GOLD") == ["GOLD"]
      assert Core.parse_tiers("SILVER") == ["SILVER"]
      assert Core.parse_tiers("ALL") == ["SILVER", "GOLD"]
      assert Core.parse_tiers(nil) == ["SILVER", "GOLD"]
    end

    test "parse_sort accepts known sorts only" do
      assert Core.parse_sort("games") == :games
      assert Core.parse_sort("pick_rate") == :pick_rate
      assert Core.parse_sort("nonsense") == :confidence
      assert Core.parse_sort(nil) == :confidence
    end
  end

  describe "patches" do
    @summary [
      %{patch: "16.23", tier: "GOLD", games: 900},
      %{patch: "16.24", tier: "GOLD", games: 400},
      %{patch: "16.24", tier: "SILVER", games: 100},
      %{patch: "16.22", tier: "SILVER", games: 50}
    ]

    test "counted_games sums the selected patches and tiers" do
      assert Core.counted_games(@summary, ["16.24"], ["SILVER", "GOLD"]) == 500
      assert Core.counted_games(@summary, ["16.24", "16.23"], ["GOLD"]) == 1300
    end

    test "overview uses the current patch when it has enough games" do
      assert Core.overview_patches(@summary, ["SILVER", "GOLD"]) == ["16.24"]
      assert Core.overview_patches(@summary, ["GOLD"]) == ["16.24"]
    end

    test "overview adds the previous patch when the current one is thin" do
      assert Core.overview_patches(@summary, ["SILVER"]) == ["16.24", "16.22"]
    end

    test "overview without data" do
      assert Core.overview_patches([], ["GOLD"]) == []
      assert Core.current_patch(@summary, ["SILVER"]) == "16.24"
      assert Core.current_patch([], ["SILVER"]) == nil
    end

    test "detail adds the previous patch when the champion has few games" do
      few = [champion_stat("Ahri", "MIDDLE", games: 10)]
      many = [champion_stat("Ahri", "MIDDLE", games: 60)]
      assert Core.detail_patches(@summary, ["GOLD"], few) == ["16.24", "16.23"]
      assert Core.detail_patches(@summary, ["GOLD"], many) == ["16.24"]
    end

    test "ddragon_version from the newest patch" do
      assert Core.ddragon_version(["16.9", "16.10"], "x") == "16.10.1"
      assert Core.ddragon_version([], "15.1.1") == "15.1.1"
    end
  end

  describe "tier_list/2" do
    defp rows do
      [
        # über zwei Ligen verteilt → wird summiert
        champion_stat("Ahri", "MIDDLE",
          games: 30,
          wins: 18,
          kills: 180,
          deaths: 90,
          assists: 210,
          physical_share: 3.0,
          magic_share: 26.0,
          true_share: 2.0
        ),
        %{champion_stat("Ahri", "MIDDLE", games: 10, wins: 4) | tier: "SILVER"},
        champion_stat("Zed", "MIDDLE", games: 100, wins: 52),
        champion_stat("Lux", "MIDDLE", games: 5, wins: 5),
        champion_stat("Garen", "TOP", games: 80, wins: 50)
      ]
    end

    test "sums rows, keeps the role and splits low-sample champions" do
      list =
        Core.tier_list(rows(),
          role: "MIDDLE",
          counted_games: 200,
          names: %{"Ahri" => "Ahri", "Zed" => "Zed"},
          pool: %{"Lux" => 4}
        )

      assert %TierList{role: "MIDDLE", min_games: 20, counted_games: 200} = list
      assert Enum.map(list.rows, & &1.champion) == ["Zed", "Ahri"]
      assert [%TierRow{champion: "Lux", low_sample: true, in_pool: true}] = list.low_sample_rows

      ahri = Enum.find(list.rows, &(&1.champion == "Ahri"))
      assert ahri.games == 40
      assert ahri.wins == 22
      assert ahri.losses == 18
      assert ahri.win_rate == 55.0
      assert ahri.pick_rate == 20.0
      assert ahri.kills == 4.5
      assert ahri.kda == 4.33
      assert ahri.damage == %{physical: 7.5, magic: 65.0, true: 5.0}
      refute ahri.in_pool
    end

    test "default sort is the cautious win rate" do
      list = Core.tier_list(rows(), role: "MIDDLE")
      # Ahri 55 % in 40 Spielen ist unsicherer als Zed 52 % in 100 Spielen.
      assert Enum.map(list.rows, & &1.champion) == ["Zed", "Ahri"]
      assert list.sort == :confidence
    end

    test "other sorts" do
      by_games = Core.tier_list(rows(), role: "MIDDLE", sort: :games, counted_games: 100)
      assert Enum.map(by_games.rows, & &1.champion) == ["Zed", "Ahri"]

      by_pick = Core.tier_list(rows(), role: "MIDDLE", sort: :pick_rate, counted_games: 100)
      assert Enum.map(by_pick.rows, & &1.champion) == ["Zed", "Ahri"]

      by_rate = Core.tier_list(rows(), role: "MIDDLE", sort: :win_rate)
      assert Enum.map(by_rate.rows, & &1.champion) == ["Ahri", "Zed"]
    end

    test "only_pool filters to the own pool" do
      list = Core.tier_list(rows(), role: "MIDDLE", pool: ["Zed"], only_pool: true)
      assert Enum.map(list.rows, & &1.champion) == ["Zed"]
      assert list.low_sample_rows == []
    end

    test "no counted games → no pick rate" do
      [row | _] = Core.tier_list(rows(), role: "TOP").rows
      assert row.pick_rate == nil
    end
  end

  describe "champion_detail/4" do
    @static %{
      version: "16.24.1",
      items: %{
        3089 => %{name: "Rabadons Todeshaube"},
        6655 => %{name: "Ludens Begleiter"},
        3157 => %{name: "Zhonyas Stundenglas"}
      },
      runes: %{8112 => %{name: "Elektrokution", icon: "x.png"}},
      spells: %{4 => %{name: "Blitz", image: "a.png"}, 14 => %{name: "Entzünden", image: "b.png"}}
    }

    test "stats, good/bad matchups and builds" do
      champion_rows = [champion_stat("Ahri", "MIDDLE", games: 50, wins: 27)]

      matchup_rows = [
        matchup_stat("Ahri", "MIDDLE", "Zed",
          games: 30,
          wins: 10,
          timeline_games_10: 20,
          gold_diff_10: -6000,
          cs_diff_10: -100,
          timeline_games_15: 0
        ),
        matchup_stat("Ahri", "MIDDLE", "Lux", games: 20, wins: 15),
        matchup_stat("Ahri", "MIDDLE", "Garen", games: 3, wins: 3),
        matchup_stat("Ahri", "TOP", "Garen", games: 50, wins: 50)
      ]

      build_rows = [
        build_stat("Ahri", "MIDDLE", :core, "6655-3089-3157", games: 20, wins: 12),
        build_stat("Ahri", "MIDDLE", :first_item, "6655", games: 30, wins: 15),
        build_stat("Ahri", "MIDDLE", :keystone, "8112", games: 40, wins: 22),
        build_stat("Ahri", "MIDDLE", :spells, "4-14", games: 40, wins: 22),
        build_stat("Ahri", "MIDDLE", :skill_order, "Q>E>W", games: 35, wins: 20),
        build_stat("Ahri", "MIDDLE", :core, "bogus", games: 5, wins: 1),
        build_stat("Ahri", "MIDDLE", :keystone, "8112", games: 9, wins: 9, opponent: "Zed")
      ]

      detail =
        Core.champion_detail(champion_rows, matchup_rows, build_rows,
          champion: "Ahri",
          role: "MIDDLE",
          counted_games: 500,
          static: @static,
          names: %{"Zed" => "Zed"}
        )

      assert %ChampionDetail{champion: "Ahri", static: %{version: "16.24.1"}} = detail
      assert %TierRow{games: 50, win_rate: 54.0, pick_rate: 10.0} = detail.stats

      assert [%{opponent: "Lux", win_rate: 75.0}] = detail.good_matchups
      assert [%{opponent: "Zed"} = zed] = detail.bad_matchups
      assert zed.gold_diff_10 == -300.0
      assert zed.cs_diff_10 == -5.0
      assert zed.gold_diff_15 == nil
      assert Enum.map(detail.matchups, & &1.opponent) == ["Zed", "Lux", "Garen"]
      assert Enum.find(detail.matchups, &(&1.opponent == "Garen")).low_sample

      assert [
               %{
                 key: [6655, 3089, 3157],
                 label: "Ludens Begleiter → Rabadons Todeshaube → Zhonyas Stundenglas"
               }
             ] =
               detail.builds.core

      assert [%{key: 6655, games: 30}] = detail.builds.first_item
      assert [%{key: 8112, label: "Elektrokution", games: 40}] = detail.builds.keystone
      assert [%{key: [4, 14], label: "Blitz + Entzünden"}] = detail.builds.spells
      assert [%{key: ["Q", "E", "W"], label: "Q > E > W"}] = detail.builds.skill_order
    end

    test "unknown champion yields an empty detail" do
      detail = Core.champion_detail([], [], [], champion: "Zed", role: "MIDDLE")
      assert detail.stats == nil
      assert detail.matchups == []
      assert detail.builds.core == []
    end
  end

  describe "parse_build_key/2" do
    test "formats" do
      assert Core.parse_build_key(:core, "3153-6673-3031") == [3153, 6673, 3031]
      assert Core.parse_build_key(:core, "3153-6673") == nil
      assert Core.parse_build_key(:first_item, "3153") == 3153
      assert Core.parse_build_key(:keystone, "8010") == 8010
      assert Core.parse_build_key(:spells, "4-14") == [4, 14]
      assert Core.parse_build_key(:skill_order, "Q>E>W") == ["Q", "E", "W"]
      assert Core.parse_build_key(:skill_order, "Q>X") == nil
      assert Core.parse_build_key(:core, "") == nil
      assert Core.parse_build_key(:first_item, "abc") == nil
    end
  end

  describe "pool/2" do
    test "counts Mid/Top champions with enough games, without remakes" do
      games =
        List.duplicate(InsightsFactory.game(champion_name: "Ahri"), 3) ++
          List.duplicate(InsightsFactory.game(champion_name: "Garen", team_position: "TOP"), 4) ++
          List.duplicate(InsightsFactory.game(champion_name: "Jinx", team_position: "BOTTOM"), 9) ++
          List.duplicate(InsightsFactory.game(champion_name: "Zed"), 2) ++
          [InsightsFactory.game(champion_name: "Zed", remake: true)]

      assert Core.pool(games) == %{"Ahri" => 3, "Garen" => 4}
      assert Core.pool(games, min_games: 2) == %{"Ahri" => 3, "Garen" => 4, "Zed" => 2}
    end
  end
end
