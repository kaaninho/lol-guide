defmodule ElixirLolCode.InsightsTest do
  use ExUnit.Case, async: false

  import ElixirLolCode.InsightsUiFixtures

  alias ElixirLolCode.Adapters.MatchStoreMemory
  alias ElixirLolCode.Insights
  alias ElixirLolCode.Insights.{Report, Row}

  setup do
    MatchStoreMemory.reset()
    :ok
  end

  describe "resolve_player/2" do
    test "returns puuid and name" do
      assert {:ok,
              %{puuid: "PUUID-ME", game_name: "Faker Fan", tag_line: "EUW", platform: "euw1"}} =
               Insights.resolve_player("Faker Fan#EUW", "euw1")
    end

    test "known (tracked) players are resolved from the store without Riot" do
      # "Missing" liefert beim RiotFake :not_found – Erfolg beweist, dass der Store genutzt wurde.
      {:ok, _} =
        MatchStoreMemory.upsert_tracked_player(%ElixirLolCode.Matches.TrackedPlayer{
          puuid: "PUUID-TRACKED",
          game_name: "Missing",
          tag_line: "EUW",
          platform: "euw1"
        })

      assert {:ok, %{puuid: "PUUID-TRACKED", game_name: "Missing", platform: "euw1"}} =
               Insights.resolve_player("missing#euw", "euw1")
    end

    test "passes validation and port errors through" do
      assert {:error, :invalid_riot_id} = Insights.resolve_player("ab", "euw1")
      assert {:error, :invalid_platform} = Insights.resolve_player("Faker Fan#EUW", "moon1")
      assert {:error, :not_found} = Insights.resolve_player("Missing#EUW", "euw1")
    end
  end

  describe "with stored games" do
    setup do
      MatchStoreMemory.put_games([
        player_game(1),
        player_game(2, win: false),
        player_game(3, opponent_champion_name: "Akali", champion_name: "Syndra"),
        player_game(4, queue_id: 440, opponent_champion_name: "Yasuo"),
        player_game(5, puuid: "SOMEONE-ELSE", match_id: "EUW1_1", opponent_champion_name: "Lux")
      ])

      :ok
    end

    test "report/2 only uses the player's solo/duo games" do
      assert %Report{games: 3, wins: 2, losses: 1} = Insights.report("PUUID-ME")
    end

    test "pick_suggestions/3 ranks own champions against an enemy" do
      assert [%Row{key: "Ahri", games: 2}] = Insights.pick_suggestions("PUUID-ME", "Zed")
      assert [] = Insights.pick_suggestions("PUUID-ME", "Zed", team_position: "TOP")
    end

    test "report_for/3 evaluates loaded games with global filters" do
      games = Insights.player_games("PUUID-ME")
      assert length(games) == 3

      assert %Report{games: 3} = Insights.report_for(games, Insights.parse_filter(%{}))

      assert %Report{games: 1, champion_pool: [%Row{key: "Syndra"}]} =
               Insights.report_for(games, Insights.parse_filter(%{"champion" => "Syndra"}))

      assert %Report{games: 0} =
               Insights.report_for(games, Insights.parse_filter(%{"role" => "TOP"}))
    end

    test "learning_curve/3 numbers over the history and evaluates the filtered games" do
      games = Insights.player_games("PUUID-ME")
      filter = Insights.parse_filter(%{"champion" => "Ahri", "min" => "1"})
      curve = Insights.learning_curve(games, filter, champion_names: %{})

      assert [%{key: "Ahri", points: points}] = curve.champions
      assert Enum.map(points, & &1.n) == [1, 2]
      assert curve.baseline_win_rate == 66.7

      assert {[%{key: "Ahri"}], 0} = Insights.visible_learning_curves(curve.champions, filter)
      assert [%{tone: :neutral}] = Insights.learning_curve_summary(curve)
    end

    test "summary/2 builds a line per section" do
      summary = "PUUID-ME" |> Insights.report() |> Insights.summary()
      assert [%{tone: :neutral, text: "Zu wenige Spiele" <> _}] = summary.matchups
    end

    test "enemy_champions/1 lists unique lane opponents sorted" do
      assert Insights.enemy_champions("PUUID-ME") == ["Akali", "Zed"]
    end
  end

  test "empty history" do
    assert %Report{games: 0} = Insights.report("PUUID-ME")
    assert Insights.enemy_champions("PUUID-ME") == []
  end
end
