defmodule ElixirLolCode.MetaTest do
  use ExUnit.Case, async: false

  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.MetaStoreMemory
  alias ElixirLolCode.Meta
  alias ElixirLolCode.Meta.{BuildsView, ChampionView, DamageShare, MatchupView}

  setup do
    MetaStoreMemory.reset()
    Meta.clear_cache()
    on_exit(&Meta.clear_cache/0)
    :ok
  end

  test "nil/empty without meta data" do
    assert Meta.champion("Ahri") == nil
    assert Meta.matchup("Ahri", nil, "Zed") == nil
    assert Meta.builds("Ahri", nil, opponent: "Zed") == nil
    assert Meta.damage_profiles() == %{}
    assert Meta.champion(nil) == nil
    assert Meta.matchup("Ahri", nil, nil) == nil
  end

  test "champion, strength and damage profiles from the store" do
    fill_summary(10)

    ingest_rows([
      champion_stat("Ahri", "MIDDLE", 60, 33, magic_share: 48.0, physical_share: 12.0)
    ])

    ingest_rows([champion_stat("Ahri", "MIDDLE", 10, 0, tier: "SILVER")])

    assert %ChampionView{games: 70, wins: 33, role: "MIDDLE"} = Meta.champion("Ahri")
    assert %ChampionView{games: 70} = Meta.champion_strength("Ahri", "MIDDLE")
    assert %{"ahri" => %DamageShare{games: 70}} = Meta.damage_profiles()
  end

  test "matchup and builds, including the match-v5 spelling of Fiddlesticks" do
    fill_summary(5)

    ingest_rows([
      matchup_stat("FiddleSticks", "JUNGLE", "Zed", 40, 25),
      build_stat("FiddleSticks", "JUNGLE", :keystone, "8128", 40, 25),
      build_stat("FiddleSticks", "JUNGLE", :keystone, "8128", 12, 8, opponent: "Zed")
    ])

    assert %MatchupView{games: 40, win_rate: 62.5} = Meta.matchup("Fiddlesticks", nil, "Zed")

    assert %BuildsView{role: "JUNGLE", rows: %{keystone: [%{key: 8128}]}, vs_opponent: vs} =
             Meta.builds("Fiddlesticks", nil, opponent: "Zed")

    assert [%{key: 8128, games: 12}] = vs.keystone
  end

  test "matchups_against lists all duels against a champion in a role" do
    fill_summary(5)

    ingest_rows([
      matchup_stat("Malphite", "TOP", "Yasuo", 60, 34),
      matchup_stat("Garen", "TOP", "Yasuo", 40, 20),
      matchup_stat("Ahri", "MIDDLE", "Yasuo", 90, 50),
      matchup_stat("Yasuo", "TOP", "Malphite", 60, 26)
    ])

    assert [%MatchupView{champion: "Malphite", games: 60}, %MatchupView{champion: "Garen"}] =
             Meta.matchups_against("Yasuo", "TOP")

    assert Meta.matchups_against("Yasuo", nil) == []
    assert Meta.matchups_against("Teemo", "TOP") == []
  end

  test "results are cached until the cache is cleared" do
    fill_summary(1)
    ingest_rows([champion_stat("Ahri", "MIDDLE", 60, 30)])
    assert %ChampionView{games: 60} = Meta.champion("Ahri")

    ingest_rows([champion_stat("Ahri", "MIDDLE", 40, 20)])
    assert %ChampionView{games: 60} = Meta.champion("Ahri")

    Meta.clear_cache()
    assert %ChampionView{games: 100} = Meta.champion("Ahri")
  end
end
