defmodule ElixirLolCode.DashboardTest do
  # Globale Memory-Adapter, LiveClientFake (Application-Env) und Caches → nicht async.
  use ExUnit.Case, async: false

  import ElixirLolCode.InsightsFactory
  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    CrawlStoreMemory,
    LaneStoreMemory,
    LiveClientFake,
    MatchStoreMemory,
    MetaStoreMemory,
    RankHistoryStoreMemory
  }

  alias ElixirLolCode.{Dashboard, Meta, StaticData}
  alias ElixirLolCode.Dashboard.{ChampionRow, Live}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.MetaCrawl.Runner
  alias ElixirLolCode.RankHistory.Snapshot

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    LaneStoreMemory.reset()
    RankHistoryStoreMemory.reset()
    MetaStoreMemory.reset()
    CrawlStoreMemory.reset()
    LiveClientFake.reset()
    Meta.clear_cache()
    StaticData.clear_cache()
    key = Application.get_env(:elixir_lol_code, :riot_api_key)

    on_exit(fn ->
      LiveClientFake.reset()
      Meta.clear_cache()
      StaticData.clear_cache()
      Application.put_env(:elixir_lol_code, :riot_api_key, key)
    end)
  end

  defp track(puuid, name, tag, attrs \\ []) do
    player =
      struct!(
        %TrackedPlayer{puuid: puuid, game_name: name, tag_line: tag, platform: "euw1"},
        attrs
      )

    {:ok, tracked} = MatchStoreMemory.upsert_tracked_player(player)
    tracked
  end

  describe "default_player/0" do
    test "nil without tracked players" do
      assert Dashboard.default_player() == nil
    end

    test "the configured player (kaaninho#EUW) wins over others" do
      track("OTHER", "Faker Fan", "EUW", auto_sync: true)
      track("KAAN", "kaaninho", "EUW")
      assert %TrackedPlayer{puuid: "KAAN"} = Dashboard.default_player()
    end

    test "otherwise the auto-sync player with the most games" do
      track("A", "a", "1", auto_sync: true)
      track("B", "b", "1", auto_sync: true)
      track("C", "c", "1")
      MatchStoreMemory.put_games([game(puuid: "B"), game(puuid: "B"), game(puuid: "C")])
      assert %TrackedPlayer{puuid: "B"} = Dashboard.default_player()
    end
  end

  test "overview: form, rank, champions with meta strength" do
    track("PUUID-ME", "Faker Fan", "EUW")

    games =
      for i <- 1..6 do
        game(
          puuid: "PUUID-ME",
          win: i != 1,
          champion_name: if(i <= 4, do: "Ahri", else: "Garen"),
          team_position: if(i <= 4, do: "MIDDLE", else: "TOP"),
          started_at: DateTime.add(~U[2026-12-18 20:00:00Z], -i * 3600, :second)
        )
      end

    MatchStoreMemory.put_games(games)

    :ok =
      RankHistoryStoreMemory.record_snapshot(%Snapshot{
        puuid: "PUUID-ME",
        queue: :solo_duo,
        tier: "GOLD",
        rank: "II",
        league_points: 42,
        recorded_at: ~U[2026-12-18 21:00:00Z]
      })

    fill_summary(30)
    ingest_rows([champion_stat("Ahri", "MIDDLE", 200, 110)])

    overview = Dashboard.overview("PUUID-ME")

    assert overview.form.recent_games == 6
    assert overview.form.streak == %{kind: :loss, count: 1}
    assert overview.rank.current.tier == "GOLD"
    assert is_binary(overview.version)

    assert [
             %ChampionRow{champion: "Ahri", games: 4, strength: :strong, meta: %{games: 200}},
             %ChampionRow{champion: "Garen", games: 2, strength: nil, meta: nil}
           ] = overview.champions
  end

  describe "live/2" do
    setup do
      track("PUUID-ME", "Faker Fan", "EUW")
      :ok
    end

    test "in game: champion, lane opponent and item advice" do
      player = Dashboard.default_player()

      assert %Live{state: :in_game, champion: "Ahri", opponent: "Zed", opponent_basis: :position} =
               live = Dashboard.live(player, prepare: true)

      assert %ElixirLolCode.ItemAdvice.Advice{champion_id: "Ahri"} = live.advice
      assert %{record: %{games: 0}} = Dashboard.matchup("PUUID-ME", "Ahri", "Zed")
      assert Dashboard.matchup("PUUID-ME", "Ahri", nil) == nil
    end

    test "not in game, errors and someone else" do
      player = Dashboard.default_player()

      LiveClientFake.put_response({:error, :not_in_game})
      assert %Live{state: :not_in_game} = Dashboard.live(player)

      LiveClientFake.put_response({:error, {:transport_error, :econnrefused}})
      assert %Live{state: :not_in_game} = Dashboard.live(player)

      raw = put_in(LiveClientFake.fixture(), ["activePlayer", "riotId"], "Enemy Mid#EUW")
      LiveClientFake.put_response({:ok, raw})
      assert %Live{state: :other_player, other_riot_id: "Enemy Mid#EUW"} = Dashboard.live(player)
    end
  end

  test "data status, API key and crawler pause" do
    player = track("PUUID-ME", "Faker Fan", "EUW")

    Application.put_env(:elixir_lol_code, :riot_api_key, "RGAPI-test")
    assert %{sync: %{state: :idle}, key_configured?: true} = Dashboard.data_status(player)

    Application.put_env(:elixir_lol_code, :riot_api_key, nil)
    assert %{key_configured?: false} = Dashboard.data_status(player)

    assert %{state: :disabled} = Dashboard.crawl_status()
    assert :ok = Dashboard.pause_crawler()
    assert CrawlStoreMemory.get_state(Runner.state_key()) == %{"paused" => true}
    assert :ok = Dashboard.resume_crawler()
    assert CrawlStoreMemory.get_state(Runner.state_key()) == %{"paused" => false}
  end
end
