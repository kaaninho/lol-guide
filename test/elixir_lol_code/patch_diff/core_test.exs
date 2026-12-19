defmodule ElixirLolCode.PatchDiff.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, MatchupStat}
  alias ElixirLolCode.PatchDiff.{BuildPick, BuildShift, ChampionDiff, MatchupShift, Side}
  alias ElixirLolCode.PatchDiff.Core

  @summary [
    %{patch: "16.24", tier: "GOLD", games: 600},
    %{patch: "16.24", tier: "SILVER", games: 400},
    %{patch: "16.23", tier: "GOLD", games: 1000},
    %{patch: "16.22", tier: "GOLD", games: 900},
    %{patch: "16.24", tier: "PLATINUM", games: 50}
  ]

  defp champ(patch, games, wins, opts \\ []) do
    struct!(
      %ChampionStat{
        patch: patch,
        tier: Keyword.get(opts, :tier, "GOLD"),
        champion: Keyword.get(opts, :champion, "Ahri"),
        role: Keyword.get(opts, :role, "MIDDLE"),
        games: games,
        wins: wins
      },
      Keyword.drop(opts, [:tier, :champion, :role])
    )
  end

  defp duel(patch, opponent, games, wins, opts \\ []) do
    %MatchupStat{
      patch: patch,
      tier: Keyword.get(opts, :tier, "GOLD"),
      champion: "Ahri",
      role: Keyword.get(opts, :role, "MIDDLE"),
      opponent: opponent,
      games: games,
      wins: wins
    }
  end

  defp build(patch, kind, key, games, wins) do
    %BuildStat{
      patch: patch,
      tier: "GOLD",
      champion: "Ahri",
      role: "MIDDLE",
      kind: kind,
      key: key,
      games: games,
      wins: wins
    }
  end

  describe "patches/1, new_patch?/1, patch_games/2" do
    test "current and previous patch from the counted tiers" do
      assert Core.patches(@summary) == {"16.24", "16.23"}
      assert Core.patch_games(@summary, "16.24") == 1000
      refute Core.new_patch?(@summary)
    end

    test "a new patch has fewer than #{300} counted games" do
      summary = [%{patch: "16.25", tier: "GOLD", games: 120} | @summary]
      assert Core.patches(summary) == {"16.25", "16.24"}
      assert Core.new_patch?(summary)
    end

    test "only one patch or none" do
      assert Core.patches([%{patch: "16.24", tier: "GOLD", games: 10}]) == {"16.24", nil}
      assert Core.patches([]) == {nil, nil}
      refute Core.new_patch?([])
    end
  end

  describe "wilson/2 and significant?/4" do
    test "Wilson interval in percent" do
      assert {lo, hi} = Core.wilson(55, 100)
      assert_in_delta lo, 45.2, 0.1
      assert_in_delta hi, 64.4, 0.1
      assert Core.wilson(0, 0) == nil
      assert {+0.0, _} = Core.wilson(0, 10)
    end

    test "distance larger than the combined uncertainty" do
      # 60 % vs. 45 % bei je 300 Spielen: SE ≈ 4,0 Punkte → 15 > 7,9.
      assert Core.significant?(180, 300, 135, 300)
      # 53 % vs. 50 % bei je 100 Spielen: Rauschen.
      refute Core.significant?(53, 100, 50, 100)
      refute Core.significant?(1, 0, 1, 10)
      # Kein Streuen auf beiden Seiten, aber verschieden.
      assert Core.significant?(30, 30, 0, 30)
      refute Core.significant?(30, 30, 30, 30)
    end
  end

  describe "champion/6" do
    test "win rate, pick rate and KDA per patch with significant rise" do
      rows = [
        champ("16.24", 300, 180, kills: 1500, deaths: 1200, assists: 2100),
        champ("16.23", 150, 66, kills: 600, deaths: 750, assists: 900, tier: "SILVER"),
        champ("16.23", 150, 69, kills: 600, deaths: 750, assists: 900),
        # ignoriert: andere Rolle, Liga, Champion, älterer Patch
        champ("16.24", 500, 100, role: "TOP"),
        champ("16.24", 500, 100, tier: "PLATINUM"),
        champ("16.24", 500, 100, champion: "Zed"),
        champ("16.22", 500, 100)
      ]

      assert %ChampionDiff{
               status: :ok,
               current_patch: "16.24",
               previous_patch: "16.23",
               current: %Side{games: 300, wins: 180, win_rate: 60.0, pick_rate: 30.0, kda: 3.0},
               previous: %Side{games: 300, wins: 135, win_rate: 45.0, pick_rate: 30.0, kda: 2.0},
               win_rate_delta: 15.0,
               pick_rate_delta: +0.0,
               kda_delta: 1.0,
               trend: :up
             } = Core.champion(@summary, "ahri", "MIDDLE", rows, [], [])
    end

    test "small differences stay in the noise, too few games are honest" do
      steady = [champ("16.24", 100, 53), champ("16.23", 100, 50)]

      assert %{trend: :steady, win_rate_delta: 3.0} =
               Core.champion(@summary, "Ahri", "MIDDLE", steady, [], [])

      few = [champ("16.24", 29, 25), champ("16.23", 200, 80)]

      assert %{trend: :too_few, status: :ok} =
               Core.champion(@summary, "Ahri", "MIDDLE", few, [], [])

      down = [champ("16.24", 400, 160), champ("16.23", 400, 220)]

      assert %{trend: :down, win_rate_delta: -15.0} =
               Core.champion(@summary, "Ahri", "MIDDLE", down, [], [])
    end

    test "only one patch with data" do
      summary = [%{patch: "16.24", tier: "GOLD", games: 100}]

      assert %ChampionDiff{
               status: :only_one_patch,
               previous_patch: nil,
               previous: nil,
               win_rate_delta: nil,
               trend: :too_few,
               matchups: []
             } = Core.champion(summary, "Ahri", "MIDDLE", [champ("16.24", 40, 20)], [], [])
    end

    test "champion missing in one of the patches, nil without any games" do
      assert %{status: :missing_previous, previous: nil} =
               Core.champion(@summary, "Ahri", "MIDDLE", [champ("16.24", 40, 20)], [], [])

      assert %{status: :missing_current, current: nil, trend: :too_few} =
               Core.champion(@summary, "Ahri", "MIDDLE", [champ("16.23", 40, 20)], [], [])

      assert Core.champion(@summary, "Ahri", "MIDDLE", [champ("16.22", 40, 20)], [], []) == nil
    end

    test "build shifts: new popular core, unchanged keystone, too few first items" do
      builds = [
        build("16.24", :core, "6655-3089-3157", 60, 36),
        build("16.24", :core, "3152-3089-3157", 40, 20),
        build("16.23", :core, "3152-3089-3157", 70, 35),
        build("16.23", :core, "6655-3089-3157", 30, 14),
        # unvollständige Kerne zählen nicht
        build("16.24", :core, "3152-3089", 500, 250),
        build("16.24", :keystone, "8112", 90, 50),
        build("16.23", :keystone, "8112", 80, 40),
        build("16.24", :first_item, "6655", 10, 6),
        build("16.23", :first_item, "3152", 50, 25)
      ]

      diff = Core.champion(@summary, "Ahri", "MIDDLE", [champ("16.24", 100, 50)], [], builds)

      assert [
               %BuildShift{kind: :core} = core,
               %BuildShift{kind: :first_item} = first,
               %BuildShift{kind: :keystone} = keystone
             ] = diff.builds

      assert %BuildShift{
               changed?: true,
               enough?: true,
               current: %BuildPick{
                 key: [6655, 3089, 3157],
                 games: 60,
                 share: 60.0,
                 win_rate: 60.0
               },
               previous: %BuildPick{key: [3152, 3089, 3157], share: 70.0, win_rate: 50.0},
               previous_now: %BuildPick{key: [3152, 3089, 3157], share: 40.0}
             } = core

      assert %BuildShift{changed?: false, enough?: true, current: %{key: 8112}} = keystone
      assert %BuildShift{changed?: false, enough?: false, current: %{key: 6655}} = first
    end

    test "matchup shifts: strongest changes with minimum games in both patches" do
      matchups = [
        duel("16.24", "Zed", 60, 42),
        duel("16.23", "Zed", 60, 24),
        duel("16.24", "Lux", 40, 20),
        duel("16.23", "Lux", 40, 22),
        duel("16.24", "Syndra", 30, 9),
        duel("16.23", "Syndra", 30, 15),
        duel("16.24", "Yasuo", 25, 15),
        duel("16.23", "Yasuo", 25, 14),
        # zu wenige Spiele im Vorpatch
        duel("16.24", "Akali", 100, 90),
        duel("16.23", "Akali", 19, 1),
        # andere Rolle
        duel("16.24", "Garen", 100, 90, role: "TOP"),
        duel("16.23", "Garen", 100, 10, role: "TOP")
      ]

      diff = Core.champion(@summary, "Ahri", "MIDDLE", [champ("16.24", 100, 50)], matchups, [])

      assert [
               %MatchupShift{opponent: "Zed", delta: 30.0, significant?: true},
               %MatchupShift{opponent: "Syndra", delta: -20.0, significant?: false},
               %MatchupShift{opponent: "Lux", delta: -5.0}
             ] = diff.matchups
    end
  end

  describe "role/3 and overview/3" do
    test "most played role unless given" do
      rows = [champ("16.24", 10, 5, role: "TOP"), champ("16.23", 30, 5), champ("16.24", 5, 1)]
      assert Core.role(rows, "Ahri", nil) == "MIDDLE"
      assert Core.role(rows, "Ahri", "TOP") == "TOP"
      assert Core.role([], "Ahri", nil) == nil
    end

    test "overview drops champions without data" do
      diff = Core.champion(@summary, "Ahri", "MIDDLE", [champ("16.24", 40, 20)], [], [])

      assert %{
               current_patch: "16.24",
               previous_patch: "16.23",
               current_games: 1000,
               new_patch?: false,
               champions: [^diff],
               names: %{"Ahri" => "Ahri"}
             } = Core.overview(@summary, [diff, nil], %{"Ahri" => "Ahri"})
    end
  end
end
