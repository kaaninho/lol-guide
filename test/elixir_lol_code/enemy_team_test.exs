defmodule ElixirLolCode.EnemyTeamTest do
  # Globale Memory-Adapter, StaticData- und Profil-Cache → nicht async.
  use ExUnit.Case, async: false

  import ElixirLolCode.EnemyTeamFixtures
  import ExUnit.CaptureLog

  alias ElixirLolCode.Adapters.{LiveClientFake, MatchStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.{EnemyTeam, Meta, MetaFixtures}
  alias ElixirLolCode.EnemyTeam.{DamageProfile, Report}
  alias ElixirLolCode.LiveClient.Core, as: LiveCore
  alias ElixirLolCode.LiveGame
  alias ElixirLolCode.StaticData

  setup do
    MatchStoreMemory.reset()
    StaticData.clear_cache()
    EnemyTeam.clear_cache()
    MetaStoreMemory.reset()
    Meta.clear_cache()

    on_exit(fn ->
      StaticData.clear_cache()
      EnemyTeam.clear_cache()
      MetaStoreMemory.reset()
      Meta.clear_cache()
    end)
  end

  defp game do
    {{:ok, game}, _log} = with_log(fn -> LiveGame.fetch("Faker Fan#EUW", "euw1") end)
    game
  end

  test "damage_profiles/0 aggregates all stored matches and caches until the count changes" do
    :ok = store_damage_matches([{"Zed", 900, 50, 50}, {"Lux", 0, 1000, 0}], 5)

    profiles = EnemyTeam.damage_profiles()
    assert %DamageProfile{games: 5, physical: 0.9, source: :matches} = profiles["zed"]
    assert %DamageProfile{games: 5, magic: 1.0} = profiles["lux"]

    # Gleiche Anzahl Matches → Cache (auch wenn sich die Daten geändert hätten)
    MatchStoreMemory.reset()
    :ok = store_damage_matches([{"Zed", 0, 1000, 0}], 5)
    assert EnemyTeam.damage_profiles() == profiles

    # Neues Match → neu berechnet
    :ok = store_damage_matches([{"Zed", 0, 1000, 0}], 1, "EUW1_NEW")

    assert %DamageProfile{games: 6, physical: +0.0, magic: 1.0} =
             EnemyTeam.damage_profiles()["zed"]
  end

  test "damage_profiles/0 prefers meta profiles with enough games" do
    :ok = store_damage_matches([{"Zed", 900, 50, 50}, {"Lux", 0, 1000, 0}], 5)
    MetaFixtures.fill_summary(2)

    MetaFixtures.ingest_rows([
      MetaFixtures.champion_stat("Zed", "MIDDLE", 300, 150,
        physical_share: 210.0,
        true_share: 90.0
      ),
      MetaFixtures.champion_stat("Lux", "UTILITY", 10, 5, magic_share: 10.0)
    ])

    profiles = EnemyTeam.damage_profiles()
    assert %DamageProfile{source: :meta, games: 300, physical: 0.7} = profiles["zed"]
    assert %DamageProfile{source: :matches, games: 5} = profiles["lux"]

    {:ok, report} = EnemyTeam.analyze(game())
    assert report.damage.from_meta == 1
    assert report.meta == %{patches: ["16.24"], enemies: 1}
  end

  test "analyze/2 with spectator data only" do
    :ok = store_damage_matches([{"Zed", 800, 100, 100}], 5)

    assert {:ok, %Report{live?: false, meta: nil} = report} = EnemyTeam.analyze(game())

    assert Enum.map(report.enemies, & &1.champion_name) ==
             ["Zed", "Wukong", "Cho'Gath", "Lux", "Champion 950"]

    zed = Enum.find(report.enemies, &(&1.champion_id == "Zed"))
    assert %DamageProfile{source: :matches, games: 5, physical: 0.8} = zed.damage
    lux = Enum.find(report.enemies, &(&1.champion_id == "Lux"))
    assert lux.damage.source == :ddragon
    assert Enum.all?(report.enemies, &is_nil(&1.live))
    assert report.damage.known == 4
  end

  test "analyze/2 with live client data marks the live values" do
    {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())

    assert {:ok, %Report{live?: true, game_time: 1534.7} = report} =
             EnemyTeam.analyze(game(), snapshot)

    wukong = Enum.find(report.enemies, &(&1.champion_id == "MonkeyKing"))
    # Blutdürster (3400) + Totem (unbekannt → 0) + Level 12 / 3 / 4 / 4
    assert wukong.live.item_gold == 3400
    assert wukong.live.strength == 3400 + 2400 + 450 + 200 - 600
    assert Enum.any?(report.threats, &(&1.kind == :stealth))
  end

  test "analyze/2 without the searched player in the game" do
    game = %{game() | me: nil}
    assert EnemyTeam.analyze(game) == {:error, :no_player}
  end
end
