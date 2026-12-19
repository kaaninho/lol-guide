defmodule ElixirLolCode.Meta.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Core, MatchupStat}

  describe "patch_key/1" do
    test "takes major.minor of a game version" do
      assert Core.patch_key("16.24.512.1234") == "16.24"
      assert Core.patch_key("16.3.1") == "16.3"
    end

    test "rejects unusable input" do
      assert Core.patch_key("garbage") == nil
      assert Core.patch_key("x.y.z") == nil
      assert Core.patch_key(nil) == nil
    end
  end

  test "sort_patches/1 sorts numerically, newest first, without duplicates" do
    assert Core.sort_patches(["16.9", "16.10", "15.24", "16.10"]) == ["16.10", "16.9", "15.24"]
  end

  test "current_patch/1 picks the highest patch from the summary" do
    summary = [
      %{patch: "16.9", tier: "GOLD", games: 5},
      %{patch: "16.10", tier: "SILVER", games: 1}
    ]

    assert Core.current_patch(summary) == "16.10"
    assert Core.current_patch([]) == nil
  end

  describe "patches_for/3" do
    test "only the current patch when it has enough games" do
      assert Core.patches_for(["16.23", "16.24"], 50, 50) == ["16.24"]
    end

    test "adds the previous patch when the current one is too thin" do
      assert Core.patches_for(["16.22", "16.23", "16.24"], 49, 50) == ["16.24", "16.23"]
    end

    test "only one patch available or none" do
      assert Core.patches_for(["16.24"], 0, 50) == ["16.24"]
      assert Core.patches_for([], 0, 50) == []
    end
  end

  test "sum_champion_stats/1 adds counters per champion and role across patches and tiers" do
    rows = [
      %ChampionStat{
        patch: "16.24",
        tier: "GOLD",
        champion: "Yasuo",
        role: "MIDDLE",
        games: 2,
        wins: 1,
        kills: 10,
        physical_share: 1.6,
        true_share: 0.4
      },
      %ChampionStat{
        patch: "16.23",
        tier: "SILVER",
        champion: "Yasuo",
        role: "MIDDLE",
        games: 1,
        wins: 1,
        kills: 3,
        physical_share: 0.9,
        true_share: 0.1
      },
      %ChampionStat{patch: "16.24", tier: "GOLD", champion: "Yasuo", role: "TOP", games: 1}
    ]

    assert [mid, top] = rows |> Core.sum_champion_stats() |> Enum.sort_by(& &1.role)

    assert %ChampionStat{
             patch: nil,
             tier: nil,
             champion: "Yasuo",
             role: "MIDDLE",
             games: 3,
             wins: 2,
             kills: 13
           } = mid

    assert_in_delta mid.physical_share, 2.5, 1.0e-9
    assert_in_delta mid.true_share, 0.5, 1.0e-9
    assert %ChampionStat{role: "TOP", games: 1} = top
  end

  test "sum_matchup_stats/1 adds counters per champion, role and opponent" do
    rows = [
      %MatchupStat{
        patch: "16.24",
        tier: "GOLD",
        champion: "Yasuo",
        role: "MIDDLE",
        opponent: "Zed",
        games: 1,
        wins: 1,
        timeline_games_10: 1,
        gold_diff_10: 300
      },
      %MatchupStat{
        patch: "16.24",
        tier: "SILVER",
        champion: "Yasuo",
        role: "MIDDLE",
        opponent: "Zed",
        games: 1,
        timeline_games_10: 1,
        gold_diff_10: -100
      },
      %MatchupStat{
        patch: "16.24",
        tier: "GOLD",
        champion: "Yasuo",
        role: "MIDDLE",
        opponent: "Ahri",
        games: 1
      }
    ]

    summed = Core.sum_matchup_stats(rows)
    zed = Enum.find(summed, &(&1.opponent == "Zed"))

    assert length(summed) == 2

    assert %MatchupStat{
             patch: nil,
             tier: nil,
             games: 2,
             wins: 1,
             timeline_games_10: 2,
             gold_diff_10: 200
           } = zed
  end

  test "sum_build_stats/1 keeps kind, opponent and key apart" do
    base = %{patch: "16.24", tier: "GOLD", champion: "Yasuo", role: "MIDDLE"}

    rows = [
      struct(BuildStat, Map.merge(base, %{kind: :keystone, key: "8010", games: 2, wins: 1})),
      struct(
        BuildStat,
        Map.merge(base, %{kind: :keystone, key: "8010", tier: "SILVER", games: 1, wins: 1})
      ),
      struct(
        BuildStat,
        Map.merge(base, %{kind: :keystone, key: "8010", opponent: "Zed", games: 1})
      ),
      struct(BuildStat, Map.merge(base, %{kind: :first_item, key: "8010", games: 1}))
    ]

    summed = Core.sum_build_stats(rows)

    assert length(summed) == 3

    assert %BuildStat{games: 3, wins: 2, patch: nil, tier: nil} =
             Enum.find(summed, &(&1.kind == :keystone and &1.opponent == ""))
  end

  test "win_rate/1" do
    assert Core.win_rate(%{games: 4, wins: 3}) == 0.75
    assert Core.win_rate(%{games: 0, wins: 0}) == nil
  end

  test "BuildStat.kinds/0 lists the stored kinds" do
    assert BuildStat.kinds() == [:core, :first_item, :keystone, :spells, :skill_order]
  end
end
