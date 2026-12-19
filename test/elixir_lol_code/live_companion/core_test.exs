defmodule ElixirLolCode.LiveCompanion.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.LiveClient.{Player, Snapshot}
  alias ElixirLolCode.LiveCompanion.{CheatSheet, Core, ItemComparison, Side}
  alias ElixirLolCode.LiveGame.Record
  alias ElixirLolCode.Matchups.Card
  alias ElixirLolCode.Meta.{BuildRow, BuildsView, MatchupView, Source}

  @items %{
    1001 => %{name: "Stiefel", gold: 300, finished: false},
    1058 => %{name: "Unnötig großer Stab", gold: 1200, finished: false},
    3089 => %{name: "Rabadons Todeshaube", gold: 3600, finished: true},
    3142 => %{name: "Youmuus Geistklinge", gold: 3000, finished: true},
    3157 => %{name: "Zhonyas Stundenglas", gold: 3250, finished: true},
    3340 => %{name: "Totem", gold: 0, finished: false},
    4645 => %{name: "Schattenflamme", gold: 3200, finished: true},
    6655 => %{name: "Ludens Begleiter", gold: 2750, finished: true}
  }

  @runes %{8112 => %{name: "Elektrokution"}, 8229 => %{name: "Arkaner Komet"}}

  defp player(attrs), do: struct!(%Player{team: :order}, attrs)

  defp snapshot(me_attrs, enemy_attrs) do
    %Snapshot{
      active_riot_id: "Me#EUW",
      me: player([champion_id: "Ahri", champion_name: "Ahri", position: "MIDDLE"] ++ me_attrs),
      enemies: Enum.map(enemy_attrs, fn attrs -> player([team: :chaos] ++ attrs) end)
    }
  end

  describe "lane_opponent/2" do
    test "same position wins over the fallback" do
      snap =
        snapshot([], [
          [champion_id: "Zed", position: "MIDDLE"],
          [champion_id: "Lux", position: "UTILITY"]
        ])

      assert {%Player{champion_id: "Zed"}, :position} = Core.lane_opponent(snap, "Lux")
    end

    test "without positions the fallback champion is used (case-insensitive)" do
      snap = snapshot([], [[champion_id: "Zed"], [champion_id: "Lux"]])
      assert {%Player{champion_id: "Lux"}, :fallback} = Core.lane_opponent(snap, "lux")
      assert Core.lane_opponent(snap, nil) == nil
      assert Core.lane_opponent(snap, "Garen") == nil
    end

    test "nil without me" do
      assert Core.lane_opponent(%Snapshot{}, "Zed") == nil
    end
  end

  describe "item_comparison/3" do
    test "item advantage with more finished items and level advantage incl. level 6" do
      snap =
        snapshot([level: 6, items: [6655, 4645, 1001, 3340]], [
          [
            champion_id: "Zed",
            champion_name: "Zed",
            position: "MIDDLE",
            level: 5,
            items: [3142, 1058]
          ]
        ])

      assert %ItemComparison{
               me: %Side{finished_items: [6655, 4645], finished_count: 2, item_value: 6250},
               opponent: %Side{champion_name: "Zed", finished_count: 1, item_value: 4200},
               opponent_basis: :position,
               value_diff: 2050,
               finished_diff: 1,
               level_diff: 1,
               verdict: :ahead,
               level_verdict: :ahead,
               breakpoint: 6
             } = cmp = Core.item_comparison(snap, @items)

      assert cmp.summary == "Du: 2 fertige Items (6.250 g) · Gegner: 1 (4.200 g)"
      assert cmp.advice == "Item-Vorteil – guter Moment für Trades"
      assert cmp.level_text =~ "Level-Vorteil (6 vs. 5)"
      assert cmp.level_text =~ "du hast Level 6 erreicht"
    end

    test "disadvantage and level disadvantage" do
      snap =
        snapshot([level: 10, items: [1058]], [
          [champion_id: "Zed", position: "MIDDLE", level: 11, items: [3142, 1058]]
        ])

      cmp = Core.item_comparison(snap, @items)
      assert cmp.verdict == :behind
      assert cmp.level_verdict == :behind
      assert cmp.breakpoint == 11
      assert cmp.summary =~ "Du: 0 fertige Items (1.200 g)"
      assert cmp.advice =~ "Item-Nachteil"
      assert cmp.level_text =~ "er hat Level 11 erreicht"
    end

    test "even when the difference is small" do
      snap =
        snapshot([level: 8, items: [3089]], [
          [champion_id: "Zed", position: "MIDDLE", level: 8, items: [3142]]
        ])

      cmp = Core.item_comparison(snap, @items)
      assert cmp.verdict == :even
      assert cmp.level_verdict == :even
      assert cmp.breakpoint == nil
      assert cmp.level_text == "Gleiches Level (8)"
      assert cmp.advice =~ "Items ausgeglichen"
    end

    test "nil without a lane opponent or without me" do
      snap = snapshot([items: [3089]], [[champion_id: "Zed", items: [3142]]])
      assert Core.item_comparison(snap, @items) == nil

      assert %ItemComparison{opponent_basis: :fallback} =
               Core.item_comparison(snap, @items, "Zed")

      assert Core.item_comparison(%Snapshot{}, @items, "Zed") == nil
    end

    test "unknown items count as 0 gold and not finished" do
      side = Core.side(player(items: [999_999, 3089]), @items)
      assert %Side{finished_items: [3089], item_value: 3600} = side
    end
  end

  describe "item_verdict/2 thresholds" do
    test "value lead alone or with an extra finished item" do
      t = Core.thresholds()
      assert Core.item_verdict(t.value_lead, 0) == :ahead
      assert Core.item_verdict(t.value_lead - 1, 0) == :even
      assert Core.item_verdict(t.value_lead_with_item, 1) == :ahead
      assert Core.item_verdict(t.value_lead_with_item - 1, 1) == :even
      assert Core.item_verdict(-t.value_lead_with_item, -1) == :behind
      assert Core.item_verdict(-t.value_lead, 0) == :behind
    end
  end

  describe "breakpoint/2" do
    test "the highest level step exactly one side has reached" do
      assert Core.breakpoint(6, 5) == 6
      assert Core.breakpoint(5, 6) == 6
      assert Core.breakpoint(6, 6) == nil
      assert Core.breakpoint(7, 6) == nil
      assert Core.breakpoint(11, 9) == 11
      assert Core.breakpoint(16, 5) == 16
    end
  end

  defp source(games, min \\ 30),
    do: %Source{patches: ["16.24"], tiers: ["SILVER", "GOLD"], games: games, min_games: min}

  defp matchup(games, win_rate, gold_10, gold_15, timeline \\ 100) do
    %MatchupView{
      champion: "Ahri",
      role: "MIDDLE",
      opponent: "ZED",
      source: source(games),
      games: games,
      win_rate: win_rate,
      gold: %{at_10: gold_10, at_15: gold_15},
      timeline_games: %{at_10: timeline, at_15: timeline}
    }
  end

  describe "phase/1" do
    test "leads early but loses overall" do
      assert {:early, text} = Core.phase(matchup(200, 46.0, 150.0, 400.0))
      assert text =~ "früh Druck machen, späte Phase meiden"
      assert text =~ "Ø Gold @15 +400"
      assert text =~ "46,0 %"
    end

    test "behind early but wins overall" do
      assert {:late, text} = Core.phase(matchup(200, 54.0, -300.0, -500.0))
      assert text =~ "du skalierst"
    end

    test "strong, hard and even" do
      assert {:strong, _} = Core.phase(matchup(200, 55.0, 100.0, 300.0))
      assert {:hard, _} = Core.phase(matchup(200, 45.0, -100.0, -300.0))
      assert {:even, _} = Core.phase(matchup(200, 50.0, 0.0, 100.0))
      assert {:strong, _} = Core.phase(matchup(200, 53.0, 0.0, 100.0))
      assert {:hard, _} = Core.phase(matchup(200, 47.0, 0.0, 100.0))
    end

    test "falls back to @10 when @15 has too few timeline games" do
      view = %{
        matchup(200, 46.0, 300.0, 900.0)
        | timeline_games: %{at_10: 50, at_15: 5}
      }

      assert {:early, text} = Core.phase(view)
      assert text =~ "@10 +300"
    end

    test "thin data" do
      assert {:thin, text} = Core.phase(matchup(29, 40.0, 500.0, 500.0))
      assert text =~ "Zu wenige Meta-Daten"
      assert {:thin, text} = Core.phase(matchup(200, 40.0, 500.0, 500.0, 10))
      assert text =~ "Timeline"
      assert {:thin, _} = Core.phase(nil)
    end
  end

  defp card(games, wins, scope) do
    %Card{
      champion: "Ahri",
      opponent: "Zed",
      record: %Record{
        games: games,
        wins: wins,
        losses: games - wins,
        win_rate: wins / max(games, 1) * 100
      },
      scope: scope,
      lane: %{
        gold: %{at_10: 120.0, at_15: 310.0},
        cs: %{at_10: 3.0, at_15: 6.0},
        xp: %{at_10: nil, at_15: nil},
        games: games
      }
    }
  end

  describe "own_record/1" do
    test "with enough games incl. lane diffs" do
      assert %{games: 4, wins: 3, enough?: true, gold_15: 310.0, cs_15: 6.0} =
               Core.own_record(card(4, 3, :matchup))
    end

    test "lane diffs only when they belong to the matchup" do
      assert %{games: 0, win_rate: nil, gold_15: nil, enough?: false} =
               Core.own_record(card(0, 0, :champion))
    end

    test "nil without card" do
      assert Core.own_record(nil) == nil
    end
  end

  defp build_row(kind, key, games, win_rate),
    do: %BuildRow{kind: kind, key: key, games: games, win_rate: win_rate, low_sample: false}

  defp builds_view(rows, vs) do
    %BuildsView{
      champion: "Ahri",
      role: "MIDDLE",
      source: source(500),
      opponent: "Zed",
      opponent_source: source(80),
      rows: rows,
      vs_opponent: vs
    }
  end

  describe "best_build/3" do
    test "prefers rows against the opponent with enough games, best win rate" do
      view =
        builds_view(
          %{
            core: [build_row(:core, [6655, 4645, 3089], 300, 55.0)],
            keystone: [build_row(:keystone, 8112, 400, 51.0)]
          },
          %{
            core: [
              build_row(:core, [6655, 3157, 3089], 40, 58.0),
              build_row(:core, [6655, 4645, 3089], 60, 52.0),
              build_row(:core, [6655, 4645, 3157], 5, 90.0),
              build_row(:core, [6655, 4645], 80, 70.0)
            ],
            keystone: [build_row(:keystone, 8229, 10, 70.0)]
          }
        )

      build = Core.best_build(view, @items, @runes)
      assert build.core_origin == :vs_opponent
      assert build.core.key == [6655, 3157, 3089]

      assert build.core.names == [
               "Ludens Begleiter",
               "Zhonyas Stundenglas",
               "Rabadons Todeshaube"
             ]

      # Keystone gegen ihn hat zu wenige Spiele → allgemein.
      assert build.keystone_origin == :general
      assert build.keystone.name == "Elektrokution"
    end

    test "nothing when all rows are thin" do
      view =
        builds_view(%{core: [build_row(:core, [6655, 4645, 3089], 10, 60.0)]}, %{})

      assert %{core: nil, core_origin: nil, keystone: nil} = Core.best_build(view, @items, @runes)
      assert %{core: nil, keystone: nil} = Core.best_build(nil)
    end
  end

  describe "cheat_sheet/1" do
    test "combines meta, own record and build into short lines" do
      sheet =
        Core.cheat_sheet(%{
          champion: "Ahri",
          opponent: "Zed",
          opponent_name: "Zed",
          role: "MIDDLE",
          meta_matchup: matchup(1234, 46.0, 150.0, 400.0),
          card: card(5, 4, :matchup),
          meta_builds:
            builds_view(%{keystone: [build_row(:keystone, 8112, 400, 51.0)]}, %{
              core: [build_row(:core, [6655, 4645, 3089], 30, 56.0)]
            }),
          items: @items,
          runes: @runes
        })

      assert %CheatSheet{phase: :early, meta: %{games: 1234, win_rate: 46.0}} = sheet

      assert sheet.short == [
               "Meta 46,0 % (1.234 Spiele): früh Druck machen, späte Phase meiden.",
               "Du vs. Zed: 4S 1N (80,0 %), Ø Gold @15 +310",
               "Build: Elektrokution · Ludens Begleiter → Schattenflamme → Rabadons Todeshaube (gegen ihn)"
             ]
    end

    test "is honest about missing data" do
      sheet = Core.cheat_sheet(%{champion: "Ahri", opponent: "Zed"})

      assert %CheatSheet{phase: :thin, meta: nil, own: nil, opponent_name: "Zed"} = sheet

      assert sheet.short == [
               "Meta: zu wenige Daten zu diesem Duell",
               "Du vs. Zed: noch keine eigenen Spiele"
             ]

      thin = Core.cheat_sheet(%{champion: "Ahri", opponent: "Zed", card: card(2, 1, :matchup)})
      assert "Du vs. Zed: erst 2 Spiel(e) – zu wenige Daten" in thin.short
    end
  end

  test "missing_gold/2" do
    assert Core.missing_gold(2400, 1300) == 1100
    assert Core.missing_gold(800, 1300) == 0
    assert Core.missing_gold(nil, 1300) == nil
  end

  test "gold/1 formats thousands" do
    assert Core.gold(6100) == "6.100"
    assert Core.gold(-1250) == "-1.250"
    assert Core.gold(0) == "0"
  end
end
