defmodule ElixirLolCode.Meta.Read.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Meta.{BuildRow, ChampionView, DamageShare, MatchupView, Source}
  alias ElixirLolCode.Meta.Read.Core

  @summary [
    %{patch: "16.24", tier: "GOLD", games: 600},
    %{patch: "16.24", tier: "SILVER", games: 400},
    %{patch: "16.23", tier: "GOLD", games: 900},
    %{patch: "16.22", tier: "GOLD", games: 900},
    %{patch: "16.24", tier: "PLATINUM", games: 50}
  ]

  describe "query_patches/1" do
    test "current and previous patch of the counted tiers" do
      assert Core.query_patches(@summary) == ["16.24", "16.23"]
      assert Core.query_patches([]) == []
    end
  end

  describe "store_ids/1" do
    test "adds the match-v5 spelling for known mismatches" do
      assert Core.store_ids("Fiddlesticks") == ["Fiddlesticks", "FiddleSticks"]
      assert Core.store_ids("Ahri") == ["Ahri"]
    end
  end

  describe "champion/4" do
    test "only the current patch when it has enough games; both tiers summed" do
      rows = [
        champion_stat("Ahri", "MIDDLE", 40, 22,
          kills: 200,
          deaths: 100,
          assists: 300,
          physical_share: 4.0,
          magic_share: 32.0,
          true_share: 4.0
        ),
        champion_stat("Ahri", "MIDDLE", 20, 8, tier: "SILVER"),
        champion_stat("Ahri", "MIDDLE", 500, 100, patch: "16.23"),
        champion_stat("Ahri", "MIDDLE", 999, 999, tier: "PLATINUM")
      ]

      assert %ChampionView{
               role: "MIDDLE",
               games: 60,
               wins: 30,
               win_rate: 50.0,
               pick_rate: 6.0,
               role_share: 100.0,
               strength: :average,
               source: %Source{patches: ["16.24"], tiers: ["SILVER", "GOLD"], games: 60}
             } = view = Core.champion(@summary, rows, "Ahri", "MIDDLE")

      assert view.kda == 5.0
      assert_in_delta view.magic, 0.8, 0.001
      refute view.source.low_sample?
    end

    test "adds the previous patch below the minimum and flags a small sample" do
      rows = [
        champion_stat("Ahri", "MIDDLE", 10, 6),
        champion_stat("Ahri", "MIDDLE", 20, 14, patch: "16.23"),
        champion_stat("Ahri", "MIDDLE", 500, 1, patch: "16.22")
      ]

      view = Core.champion(@summary, rows, "Ahri", "MIDDLE")
      assert view.source.patches == ["16.24", "16.23"]
      assert view.games == 30
      assert view.win_rate == 66.7
      assert view.source.low_sample?
      assert view.strength == nil
    end

    test "picks the most played role without a role and reports the role share" do
      rows = [
        champion_stat("Yone", "TOP", 30, 18),
        champion_stat("Yone", "MIDDLE", 90, 40)
      ]

      assert %ChampionView{role: "MIDDLE", games: 90, role_share: 75.0, strength: :weak} =
               Core.champion(@summary, rows, "yone", nil)

      assert %ChampionView{role: "TOP"} = Core.champion(@summary, rows, "Yone", "TOP")
    end

    test "nil without data" do
      assert Core.champion(@summary, [], "Ahri", nil) == nil
      assert Core.champion([], [champion_stat("Ahri", "MIDDLE", 5, 5)], "Ahri", nil) == nil

      assert Core.champion(@summary, [champion_stat("Ahri", "MIDDLE", 5, 5)], "Ahri", "TOP") ==
               nil
    end
  end

  describe "matchup/5" do
    test "win rate and average diffs, opponent compared case-insensitively" do
      rows = [
        matchup_stat("Yasuo", "MIDDLE", "Zed", 40, 18,
          timeline_games_10: 40,
          timeline_games_15: 38,
          gold_diff_10: -4000,
          gold_diff_15: -7600,
          cs_diff_10: -80,
          xp_diff_10: 400
        ),
        matchup_stat("Yasuo", "MIDDLE", "Ahri", 99, 99)
      ]

      assert %MatchupView{
               role: "MIDDLE",
               opponent: "ZED",
               games: 40,
               win_rate: 45.0,
               gold: %{at_10: -100.0, at_15: -200.0},
               cs: %{at_10: -2.0, at_15: +0.0},
               xp: %{at_10: 10.0},
               timeline_games: %{at_10: 40, at_15: 38},
               source: %Source{patches: ["16.24"], low_sample?: false}
             } = Core.matchup(@summary, rows, "Yasuo", nil, "ZED")
    end

    test "diffs are nil without timeline games" do
      rows = [matchup_stat("Yasuo", "MIDDLE", "Zed", 3, 1)]
      view = Core.matchup(@summary, rows, "Yasuo", "MIDDLE", "Zed")
      assert view.gold == %{at_10: nil, at_15: nil}
      assert view.source.low_sample?
    end

    test "nil without the duel" do
      assert Core.matchup(
               @summary,
               [matchup_stat("Yasuo", "MIDDLE", "Ahri", 3, 1)],
               "Yasuo",
               nil,
               "Zed"
             ) ==
               nil
    end
  end

  describe "matchups_against/4" do
    test "one view per champion against the opponent in the role, most games first" do
      rows = [
        matchup_stat("Malphite", "TOP", "Yasuo", 20, 12),
        matchup_stat("Malphite", "TOP", "Yasuo", 30, 16, tier: "SILVER"),
        matchup_stat("Garen", "TOP", "yasuo", 80, 40),
        matchup_stat("Garen", "MIDDLE", "Yasuo", 99, 99),
        matchup_stat("Garen", "TOP", "Zed", 99, 99),
        matchup_stat("Garen", "TOP", "Yasuo", 99, 99, tier: "PLATINUM")
      ]

      assert [
               %MatchupView{champion: "Garen", games: 80, win_rate: 50.0, opponent: "Yasuo"},
               %MatchupView{champion: "Malphite", games: 50, wins: 28, role: "TOP"}
             ] = Core.matchups_against(@summary, rows, "Yasuo", "TOP")
    end

    test "no role or no rows → []" do
      rows = [matchup_stat("Garen", "TOP", "Yasuo", 80, 40)]
      assert Core.matchups_against(@summary, rows, "Yasuo", nil) == []
      assert Core.matchups_against(@summary, [], "Yasuo", "TOP") == []
    end
  end

  describe "builds/5" do
    test "rows per kind in the Builds.Analysis key format, most played first" do
      rows = [
        build_stat("Ahri", "MIDDLE", :core, "6655-3020-4645", 30, 18),
        build_stat("Ahri", "MIDDLE", :core, "3152-3020-4645", 10, 4),
        build_stat("Ahri", "MIDDLE", :core, "broken", 50, 50),
        build_stat("Ahri", "MIDDLE", :first_item, "6655", 40, 22),
        build_stat("Ahri", "MIDDLE", :keystone, "8112", 45, 25),
        build_stat("Ahri", "MIDDLE", :spells, "4-14", 45, 25),
        build_stat("Ahri", "MIDDLE", :skill_order, "Q>W>E", 45, 25),
        build_stat("Ahri", "MIDDLE", :keystone, "8112", 30, 10, opponent: "Zed"),
        build_stat("Ahri", "MIDDLE", :keystone, "8229", 20, 15, opponent: "Zed", patch: "16.23")
      ]

      view = Core.builds(@summary, rows, "Ahri", nil, "Zed")

      assert view.role == "MIDDLE"
      assert view.source.games == 45

      assert [
               %BuildRow{key: [6655, 3020, 4645], games: 30, win_rate: 60.0, share: 75.0},
               %BuildRow{key: [3152, 3020, 4645], share: 25.0, low_sample: false}
             ] = view.rows.core

      assert [%BuildRow{key: 6655}] = view.rows.first_item
      assert [%BuildRow{key: 8112}] = view.rows.keystone
      assert [%BuildRow{key: [4, 14]}] = view.rows.spells
      assert [%BuildRow{key: ["Q", "W", "E"]}] = view.rows.skill_order

      # Gegen Zed: aktueller Patch hat 30 Spiele = Mindestzahl → nur 16.24.
      assert view.opponent == "Zed"
      assert %Source{patches: ["16.24"], games: 30} = view.opponent_source
      assert [%BuildRow{key: 8112, games: 30, win_rate: 33.3}] = view.vs_opponent.keystone
    end

    test "opponent without own rows keeps the general rows" do
      rows = [build_stat("Ahri", "MIDDLE", :keystone, "8112", 45, 25)]
      view = Core.builds(@summary, rows, "Ahri", "MIDDLE", "Zed")
      assert view.vs_opponent == %{}
      assert view.opponent_source == nil
      assert view.opponent == "Zed"
    end

    test "nil without general rows" do
      assert Core.builds(@summary, [], "Ahri", nil, nil) == nil
    end
  end

  describe "parse_key/2" do
    test "translates store keys" do
      assert Core.parse_key(:core, "1-2-3") == [1, 2, 3]
      assert Core.parse_key(:core, "1-2") == nil
      assert Core.parse_key(:first_item, "3153") == 3153
      assert Core.parse_key(:spells, "14-4") == [4, 14]
      assert Core.parse_key(:skill_order, "Q>E>W") == ["Q", "E", "W"]
      assert Core.parse_key(:skill_order, "Q>R") == nil
      assert Core.parse_key(:keystone, "x") == nil
    end
  end

  describe "damage_shares/2" do
    test "per champion over all roles, normalised to 1.0, keyed in lower case" do
      rows = [
        champion_stat("Ahri", "MIDDLE", 40, 20,
          physical_share: 4.0,
          magic_share: 32.0,
          true_share: 4.0
        ),
        champion_stat("Ahri", "TOP", 20, 10,
          physical_share: 2.0,
          magic_share: 16.0,
          true_share: 2.0
        ),
        champion_stat("Garen", "TOP", 10, 5, physical_share: 7.0, true_share: 3.0),
        champion_stat("Garen", "TOP", 50, 25,
          patch: "16.23",
          physical_share: 35.0,
          true_share: 15.0
        ),
        champion_stat("Teemo", "TOP", 10, 5)
      ]

      shares = Core.damage_shares(@summary, rows)

      assert %DamageShare{champion: "Ahri", games: 60, patches: ["16.24"]} = shares["ahri"]
      assert_in_delta shares["ahri"].magic, 0.8, 0.001
      assert %DamageShare{games: 60, patches: ["16.24", "16.23"]} = shares["garen"]
      assert_in_delta shares["garen"].true_damage, 0.3, 0.001
      refute Map.has_key?(shares, "teemo")
    end
  end
end
