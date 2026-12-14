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
end
