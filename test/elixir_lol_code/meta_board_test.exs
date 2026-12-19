defmodule ElixirLolCode.MetaBoardTest do
  use ExUnit.Case, async: false

  import ElixirLolCode.MetaBoardFixtures

  alias ElixirLolCode.Adapters.{MatchStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.{InsightsFactory, MetaBoard}
  alias ElixirLolCode.Matches.TrackedPlayer

  setup do
    MetaStoreMemory.reset()
    MatchStoreMemory.reset()
    :ok
  end

  describe "tier_list/1" do
    test "empty store" do
      list = MetaBoard.tier_list(role: "MIDDLE")
      assert list.rows == []
      assert list.patches == []
      assert list.counted_games == 0
      assert MetaBoard.total_games() == 0
    end

    test "reads the current patch, filters tiers and computes the pick rate" do
      ingest("16.24", "GOLD", [champion_stat("Ahri", "MIDDLE", games: 40, wins: 24)])
      ingest("16.24", "SILVER", [champion_stat("Ahri", "MIDDLE", games: 10, wins: 2)])
      ingest("16.23", "GOLD", [champion_stat("Zed", "MIDDLE", games: 90, wins: 50)])
      count_matches("16.24", "GOLD", 2)

      # aktueller Patch 16.24 hat nur 5 gezählte Spiele → 16.23 kommt dazu
      list = MetaBoard.tier_list(role: "MIDDLE")
      assert list.patches == ["16.24", "16.23"]
      assert list.counted_games == 5
      assert Enum.map(list.rows, & &1.champion) |> Enum.sort() == ["Ahri", "Zed"]

      gold = MetaBoard.tier_list(role: "MIDDLE", tiers: ["GOLD"])
      ahri = Enum.find(gold.rows, &(&1.champion == "Ahri"))
      assert ahri.games == 40
      assert ahri.win_rate == 60.0

      assert MetaBoard.tier_list(role: "TOP").rows == []
      assert MetaBoard.total_games() == 5
    end

    test "marks and filters the own pool" do
      ingest("16.24", "GOLD", [
        champion_stat("Ahri", "MIDDLE", games: 40, wins: 24),
        champion_stat("Zed", "MIDDLE", games: 40, wins: 20)
      ])

      list = MetaBoard.tier_list(role: "MIDDLE", pool: ["Zed"], only_pool: true)
      assert [%{champion: "Zed", in_pool: true}] = list.rows
    end
  end

  describe "champion/2" do
    test "matchups and builds of one champion" do
      ingest("16.24", "GOLD", [
        champion_stat("Ahri", "MIDDLE", games: 60, wins: 33),
        matchup_stat("Ahri", "MIDDLE", "Zed",
          games: 20,
          wins: 6,
          timeline_games_10: 20,
          gold_diff_10: -4000
        ),
        build_stat("Ahri", "MIDDLE", :keystone, "8112", games: 50, wins: 30),
        build_stat("Ahri", "MIDDLE", :keystone, "8229", games: 5, wins: 1, opponent: "Zed")
      ])

      detail = MetaBoard.champion("Ahri", role: "MIDDLE")
      assert detail.patches == ["16.24"]
      assert detail.stats.games == 60
      assert [%{opponent: "Zed", gold_diff_10: -200.0}] = detail.bad_matchups
      assert [%{key: 8112, label: "Elektrokution", games: 50}] = detail.builds.keystone
      assert detail.static.version == "16.24.1"
    end

    test "unknown champion" do
      detail = MetaBoard.champion("Nobody", role: "MIDDLE")
      assert detail.stats == nil
      assert detail.patches == []
    end
  end

  describe "pool/0" do
    test "empty without tracked players" do
      assert MetaBoard.pool() == %{}
    end

    test "uses auto-sync players' Mid/Top games" do
      {:ok, _} =
        MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
          puuid: "me",
          platform: "euw1",
          auto_sync: true
        })

      {:ok, _} =
        MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{puuid: "other", platform: "euw1"})

      games =
        for n <- 1..4 do
          InsightsFactory.game(match_id: "EUW1_#{n}", puuid: "me", champion_name: "Ahri")
        end ++
          for n <- 5..8 do
            InsightsFactory.game(match_id: "EUW1_#{n}", puuid: "other", champion_name: "Zed")
          end

      MatchStoreMemory.put_games(games)

      assert MetaBoard.pool() == %{"Ahri" => 4}
    end

    test "falls back to the tracked player with the most games" do
      for puuid <- ["a", "b"] do
        {:ok, _} =
          MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{puuid: puuid, platform: "euw1"})
      end

      MatchStoreMemory.put_games(
        for(n <- 1..3, do: InsightsFactory.game(match_id: "A#{n}", puuid: "a")) ++
          for(
            n <- 1..5,
            do: InsightsFactory.game(match_id: "B#{n}", puuid: "b", champion_name: "Garen")
          )
      )

      assert MetaBoard.pool() == %{"Garen" => 5}
    end
  end
end
