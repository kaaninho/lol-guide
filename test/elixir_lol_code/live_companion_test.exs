defmodule ElixirLolCode.LiveCompanionTest do
  # Globale Memory-Adapter, LiveClientFake und Caches → nicht async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    LaneStoreMemory,
    LiveClientFake,
    MatchStoreMemory,
    MetaStoreMemory
  }

  alias ElixirLolCode.{LiveClient, LiveCompanion, Meta, MetaFixtures, StaticData}
  alias ElixirLolCode.LiveCompanion.{CheatSheet, ItemComparison}
  alias ElixirLolCode.Matches.TrackedPlayer

  setup do
    MatchStoreMemory.reset()
    LaneStoreMemory.reset()
    BuildStoreMemory.reset()
    LiveClientFake.reset()
    StaticData.clear_cache()
    MetaStoreMemory.reset()
    Meta.clear_cache()

    on_exit(fn ->
      LiveClientFake.reset()
      StaticData.clear_cache()
      MetaStoreMemory.reset()
      Meta.clear_cache()
    end)
  end

  test "item_comparison/2 compares with the lane opponent from the live client" do
    {:ok, snapshot} = LiveClient.snapshot()

    assert %ItemComparison{
             opponent_basis: :position,
             verdict: :ahead,
             level_verdict: :ahead
           } = cmp = LiveCompanion.item_comparison(snapshot, nil)

    # Ahri: Ludens + Schattenflamme fertig, dazu Zauberschuhe, Stab, Totem.
    assert cmp.me.finished_items == [6655, 4645]
    assert cmp.opponent.champion_name == "Zed"
    assert cmp.summary == "Du: 2 fertige Items (8.250 g) · Gegner: 0 (0 g)"
    assert cmp.level_text == "Level-Vorteil (13 vs. 12)"

    assert LiveCompanion.item_comparison(nil, "Zed") == nil
  end

  test "cheat_sheet/5 combines meta matchup, meta builds and the own record" do
    MetaFixtures.fill_summary(2)

    MetaFixtures.ingest_rows([
      MetaFixtures.matchup_stat("Ahri", "MIDDLE", "Zed", 200, 90,
        timeline_games_10: 200,
        timeline_games_15: 200,
        gold_diff_10: 200 * 150,
        gold_diff_15: 200 * 400
      ),
      MetaFixtures.build_stat("Ahri", "MIDDLE", :keystone, "8112", 400, 210),
      MetaFixtures.build_stat("Ahri", "MIDDLE", :core, "6655-4645-3089", 300, 160),
      MetaFixtures.build_stat("Ahri", "MIDDLE", :core, "6655-3157-3089", 40, 25, opponent: "Zed")
    ])

    sheet =
      with_log(fn ->
        LiveCompanion.cheat_sheet("PUUID-ME", "Ahri", "MIDDLE", "Zed", %{opponent: "Zed"})
      end)
      |> elem(0)

    assert %CheatSheet{phase: :early, meta: %{games: 200, win_rate: 45.0}} = sheet
    assert sheet.phase_text =~ "früh Druck machen"
    assert sheet.own.games == 0
    assert sheet.build.keystone.name == "Elektrokution"
    assert sheet.build.keystone_origin == :general
    assert sheet.build.core_origin == :vs_opponent

    assert sheet.build.core.names == [
             "Ludens Begleiter",
             "Zhonyas Stundenglas",
             "Rabadons Todeshaube"
           ]
  end

  test "cheat_sheet/5 without puuid and without meta is honest about missing data" do
    sheet = LiveCompanion.cheat_sheet(nil, "Ahri", nil, "Zed")

    assert %CheatSheet{phase: :thin, own: nil, meta: nil} = sheet
    assert "Meta: zu wenige Daten zu diesem Duell" in sheet.short
  end

  test "find_player/2 looks up a tracked player locally" do
    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: "PUUID-ME",
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1"
      })

    assert %TrackedPlayer{puuid: "PUUID-ME"} = LiveCompanion.find_player("faker fan#euw", "euw1")
    assert LiveCompanion.find_player("Faker Fan#EUW", "na1") == nil
    assert LiveCompanion.find_player("kaputt", "euw1") == nil
  end
end
