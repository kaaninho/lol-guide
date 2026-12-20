defmodule ElixirLolCode.CoreBoundaryTest do
  @moduledoc "Tests für Logik, die beim Integrieren aus Shell/Web in die Cores gewandert ist."
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Insights.Core, as: Insights
  alias ElixirLolCode.Profiles.Core, as: Profiles

  describe "Insights.Core.enemy_champions/1" do
    test "unique, sorted, without remakes and missing opponents" do
      games = [
        game(opponent_champion_name: "Zed"),
        game(opponent_champion_name: "Akali"),
        game(opponent_champion_name: "Zed"),
        game(opponent_champion_name: "Yasuo", remake: true),
        game(opponent_champion_name: nil)
      ]

      assert Insights.enemy_champions(games) == ["Akali", "Zed"]
      assert Insights.enemy_champions([]) == []
    end
  end

  describe "Insights.Core.frequent_enemies/1" do
    test "most frequent first, ties alphabetical, without remakes and missing opponents" do
      games = [
        game(opponent_champion_name: "Zed"),
        game(opponent_champion_name: "Akali"),
        game(opponent_champion_name: "Zed"),
        game(opponent_champion_name: "Ahri"),
        game(opponent_champion_name: "Yasuo", remake: true),
        game(opponent_champion_name: nil)
      ]

      assert Insights.frequent_enemies(games) == ["Zed", "Ahri", "Akali"]
      assert Insights.frequent_enemies([]) == []
    end
  end

  describe "Insights.Core.report/2 win_rate" do
    test "is computed in the core, remakes excluded" do
      games = [game(win: true), game(win: true), game(win: false), game(win: false, remake: true)]
      assert %{games: 3, wins: 2, win_rate: 66.7} = Insights.report(games)
    end

    test "is 0.0 without games" do
      assert Insights.report([]).win_rate == 0.0
    end
  end

  describe "Profiles.Core.to_account/2" do
    test "translates account-v1 JSON" do
      raw = %{"puuid" => "P1", "gameName" => "Faker Fan", "tagLine" => "EUW"}

      assert {:ok, %{puuid: "P1", game_name: "Faker Fan", tag_line: "EUW"}} =
               Profiles.to_account(raw, {"faker fan", "euw"})
    end

    test "falls back to the searched name and tag" do
      assert {:ok, %{game_name: "Searched", tag_line: "TAG"}} =
               Profiles.to_account(%{"puuid" => "P1"}, {"Searched", "TAG"})
    end

    test "rejects JSON without puuid" do
      assert {:error, :invalid_account} = Profiles.to_account(%{"gameName" => "x"}, {"a", "b"})
    end
  end

  describe "Profiles.Core.missing_match_ids/2" do
    test "keeps order and drops stored ids" do
      stored = %{"B" => %{}, "D" => %{}}
      assert Profiles.missing_match_ids(["A", "B", "C", "D"], stored) == ["A", "C"]
      assert Profiles.missing_match_ids(["A"], %{}) == ["A"]
    end
  end

  describe "Profiles.Core game versions (Data-Dragon-Bilder)" do
    test "match summaries carry gameVersion, the profile takes the newest one" do
      newer = match_with_version(2_000, "16.24.712.1")
      older = match_with_version(1_000, "16.23.500.1")

      profile =
        Profiles.build_profile(%{
          platform: "euw1",
          account: %{"puuid" => "ME", "gameName" => "Me", "tagLine" => "EUW"},
          summoner: nil,
          league_entries: [],
          raw_matches: [older, newer]
        })

      assert Enum.map(profile.matches, & &1.game_version) == ["16.24.712.1", "16.23.500.1"]
      assert profile.game_version == "16.24.712.1"
    end

    test "no matches → no game version" do
      profile =
        Profiles.build_profile(%{
          platform: "euw1",
          account: %{"puuid" => "ME"},
          summoner: nil,
          league_entries: [],
          raw_matches: []
        })

      assert profile.game_version == nil
    end
  end

  defp match_with_version(end_ms, version) do
    %{
      "metadata" => %{"matchId" => "EUW1_#{end_ms}"},
      "info" => %{
        "gameEndTimestamp" => end_ms,
        "gameDuration" => 1800,
        "gameVersion" => version,
        "queueId" => 420,
        "participants" => [%{"puuid" => "ME", "championName" => "Ahri"}]
      }
    }
  end

  describe "Insights.Core champion display names" do
    alias ElixirLolCode.Insights.Core, as: InsightsCore
    alias ElixirLolCode.Matches.PlayerGame

    test "labels use champion_names, keys stay ids, unknown ids are humanized" do
      games = [
        %PlayerGame{
          match_id: "M1",
          puuid: "ME",
          champion_name: "MonkeyKing",
          opponent_champion_name: "AurelionSol",
          win: true
        },
        %PlayerGame{
          match_id: "M2",
          puuid: "ME",
          champion_name: "MonkeyKing",
          opponent_champion_name: "AurelionSol",
          win: false
        }
      ]

      opts = [champion_names: %{"MonkeyKing" => "Wukong"}]

      assert [%{key: "MonkeyKing", label: "Wukong"}] = InsightsCore.champion_pool(games, opts)

      assert [%{key: {"MonkeyKing", "AurelionSol"}, label: "Wukong vs. Aurelion Sol"}] =
               InsightsCore.matchups(games, opts)
    end
  end
end
