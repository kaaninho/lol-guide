defmodule ElixirLolCode.LiveGameTest do
  # Globaler MatchStoreMemory → nicht async.
  use ExUnit.Case, async: false

  import ElixirLolCode.InsightsUiFixtures
  import ExUnit.CaptureLog

  alias ElixirLolCode.Adapters.MatchStoreMemory
  alias ElixirLolCode.LiveGame
  alias ElixirLolCode.LiveGame.Game

  setup do
    MatchStoreMemory.reset()
    :ok
  end

  test "fetch/2 combines spectator, ranks, masteries and stored games" do
    MatchStoreMemory.put_games([
      player_game(1),
      player_game(2, win: false, gold_diff_at_15: -100),
      player_game(3, queue_id: 440)
    ])

    {result, log} = with_log(fn -> LiveGame.fetch("Faker Fan#EUW", "euw1") end)
    assert {:ok, %Game{} = game} = result

    assert game.queue_name == "Ranked Solo/Duo"
    assert game.me.champion_id == "Ahri"
    assert %{solo_rank: %{tier: "GOLD"}, masteries: [_, _, _]} = game.me

    zed = Enum.find(game.enemy_matchups, &(&1.enemy.champion_id == "Zed"))
    # Flex-Spiel (queue 440) zählt nicht
    assert %{games: 2, wins: 1, avg_gold_diff_at_15: 100} = zed.with_my_champion
    assert zed.likely_lane_opponent?

    players = Enum.flat_map(game.teams, & &1.participants)
    assert length(players) == 10
    assert Enum.find(players, &(&1.puuid == "PUUID-RANK-BROKEN")).rank_status == :error
    assert Enum.find(players, &(&1.puuid == "PUUID-MASTERY-BROKEN")).mastery_status == :error
    assert log =~ "rank lookup for PUUID-RANK-BROKEN failed"
  end

  test "fetch/2 maps spectator 404 to :not_in_game" do
    assert LiveGame.fetch("Offline#EUW", "euw1") == {:error, :not_in_game}
  end

  test "fetch/2 passes through account and spectator errors" do
    assert LiveGame.fetch("Missing#EUW", "euw1") == {:error, :not_found}
    assert LiveGame.fetch("LiveLimited#EUW", "euw1") == {:error, :rate_limited}
    assert LiveGame.fetch("kein-tag", "euw1") == {:error, :invalid_riot_id}
    assert LiveGame.fetch("Faker Fan#EUW", "xx9") == {:error, :invalid_platform}
  end
end
