defmodule ElixirLolCode.Meta.IngestTest do
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.MetaStoreMemory
  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Ingest, MatchupStat}
  alias ElixirLolCode.MetaFixtures
  alias ElixirLolCode.StaticData

  defmodule UnreachableGameData do
    @moduledoc false
    @behaviour ElixirLolCode.Ports.GameData
    def champions(_version), do: {:error, {:transport_error, :econnrefused}}
    def items(_version), do: {:error, {:transport_error, :econnrefused}}
    def runes(_version), do: {:error, {:transport_error, :econnrefused}}
    def summoner_spells(_version), do: {:error, {:transport_error, :econnrefused}}
  end

  setup do
    MetaStoreMemory.reset()
    StaticData.clear_cache()
    on_exit(&StaticData.clear_cache/0)
    :ok
  end

  test "counts a game for all participants into the meta store" do
    assert :ok = Ingest.ingest(MetaFixtures.match(), MetaFixtures.timeline(), "GOLD")

    assert MetaStoreMemory.patch_summary() == [%{patch: "16.24", tier: "GOLD", games: 1}]
    assert length(MetaStoreMemory.champion_stats([])) == 10
    assert length(MetaStoreMemory.matchup_stats([])) == 10

    assert [%ChampionStat{games: 1, wins: 1}] = MetaStoreMemory.champion_stats(champion: "Ahri")

    assert [%MatchupStat{gold_diff_10: -5000, timeline_games_15: 1}] =
             MetaStoreMemory.matchup_stats(champion: "Ahri", opponent: "Zed")

    # Item-Katalog aus StaticData (GameDataFake) → fertige Items erkannt
    assert [%BuildStat{key: "3089-3157-4645"}] =
             MetaStoreMemory.build_stats(champion: "Ahri", kind: :core, opponent: "")
  end

  test "the same game twice is a duplicate" do
    :ok = Ingest.ingest(MetaFixtures.match(), MetaFixtures.timeline(), "GOLD")
    assert :duplicate = Ingest.ingest(MetaFixtures.match(), MetaFixtures.timeline(), "GOLD")
    assert [%ChampionStat{games: 1}] = MetaStoreMemory.champion_stats(champion: "Ahri")
  end

  test "two games add up, tiers stay separate" do
    :ok = Ingest.ingest(MetaFixtures.match(match_id: "EUW1_1"), nil, "GOLD")
    :ok = Ingest.ingest(MetaFixtures.match(match_id: "EUW1_2"), nil, "GOLD")
    :ok = Ingest.ingest(MetaFixtures.match(match_id: "EUW1_3"), nil, "SILVER")

    assert [%ChampionStat{games: 2, wins: 2, kills: 6}] =
             MetaStoreMemory.champion_stats(champion: "Ahri", tiers: ["GOLD"])

    assert [%ChampionStat{games: 1}] =
             MetaStoreMemory.champion_stats(champion: "Ahri", tiers: ["SILVER"])
  end

  test "skipped games are not stored" do
    assert {:skipped, :wrong_queue} =
             Ingest.ingest(MetaFixtures.match(queue_id: 440), nil, "GOLD")

    assert {:skipped, :remake} = Ingest.ingest(MetaFixtures.match(remake: true), nil, "GOLD")

    assert {:skipped, :no_patch} =
             Ingest.ingest(MetaFixtures.match(game_version: ""), nil, "GOLD")

    assert {:skipped, :invalid_match} = Ingest.ingest(%{"info" => %{}}, nil, "GOLD")
    assert MetaStoreMemory.patch_summary() == []
  end

  @tag :capture_log
  test "without reachable item data the game is not counted" do
    previous = Application.fetch_env!(:elixir_lol_code, :game_data)
    Application.put_env(:elixir_lol_code, :game_data, UnreachableGameData)
    on_exit(fn -> Application.put_env(:elixir_lol_code, :game_data, previous) end)

    assert {:error, :no_item_data} =
             Ingest.ingest(MetaFixtures.match(), MetaFixtures.timeline(), "GOLD")

    assert MetaStoreMemory.patch_summary() == []
  end
end
