defmodule ElixirLolCode.Builds.CoreDeriveTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Builds.{Core, PlayerBuild}
  alias ElixirLolCode.Matches.Core, as: MatchesCore
  alias ElixirLolCode.Matches.PlayerGame

  @fixtures Path.expand("../../support/fixtures/riot", __DIR__)

  defp fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()

  defp fixture_game(n, puuid \\ "PUUID-ME") do
    raw = fixture("match_EUW1_700000000#{n}.json")
    timeline_path = Path.join(@fixtures, "timeline_EUW1_700000000#{n}.json")
    timeline = if File.exists?(timeline_path), do: fixture(Path.basename(timeline_path))
    {:ok, games} = MatchesCore.to_player_games(raw, timeline, "euw1")
    {Enum.find(games, &(&1.puuid == puuid)), raw, timeline}
  end

  describe "derive/3 from the fixtures" do
    test "match 1: items, purchase order, runes, spells and skills" do
      {game, raw, timeline} = fixture_game(1)

      assert {:ok, %PlayerBuild{} = build} = Core.derive(game, raw, timeline)

      assert build.match_id == "EUW1_7000000001"
      assert build.puuid == "PUUID-ME"
      assert build.champion_name == "Ahri"
      assert build.opponent_champion_name == "Zed"
      assert build.team_position == "MIDDLE"
      assert build.win == true
      assert build.patch == "16.24"
      assert build.ended_at == game.ended_at

      assert build.items == [3157, 3020, 4645, 1058, 3089]
      assert build.summoner_spells == [4, 14]
      assert {build.keystone, build.primary_style, build.secondary_style} == {8112, 8100, 8200}

      # Ein Heiltrank wurde per ITEM_UNDO zurückgegeben; Verkäufe/Zerstörungen zählen nicht.
      assert build.item_purchases == [1056, 2003, 1058, 3020, 4645, 1058, 3157, 3089]

      assert build.skill_order == ~w(Q W E Q Q R Q E Q E R E E)
      assert Core.skill_max_order(build.skill_order) == ~w(Q E W)
    end

    test "match 1 from the opponent's view only sees their own events" do
      {game, raw, timeline} = fixture_game(1, "PUUID-OTHER")
      {:ok, build} = Core.derive(game, raw, timeline)

      assert build.champion_name == "Zed"
      assert build.item_purchases == [1055]
      assert build.skill_order == ["Q"]
      assert build.keystone == 8010
    end

    test "match 2 has a timeline without item or skill events" do
      {game, raw, timeline} = fixture_game(2)
      {:ok, build} = Core.derive(game, raw, timeline)

      assert build.win == false
      assert build.opponent_champion_name == "Syndra"
      assert build.item_purchases == []
      assert build.skill_order == []
      assert build.keystone == 8112
    end

    test "remakes are not derived" do
      {game, raw, _timeline} = fixture_game(3)
      assert game.remake
      assert Core.derive(game, raw, nil) == {:error, :remake}
      assert Core.derive(%{game | remake: false}, raw, nil) == {:error, :remake}
    end
  end

  describe "derive/3 edge cases" do
    test "without timeline and perks" do
      game = %PlayerGame{match_id: "M", puuid: "P", champion_name: "Teemo", win: true}

      raw = %{
        "info" => %{
          "participants" => [%{"puuid" => "P", "item0" => 3115, "item6" => 3340}]
        }
      }

      assert {:ok, build} = Core.derive(game, raw, nil)
      assert build.items == [3115]
      assert build.item_purchases == []
      assert build.skill_order == []
      assert build.summoner_spells == []
      assert {build.keystone, build.primary_style, build.secondary_style} == {nil, nil, nil}
    end

    test "invalid input" do
      game = %PlayerGame{match_id: "M", puuid: "P"}
      assert Core.derive(game, nil, nil) == {:error, :invalid_match}

      assert Core.derive(game, %{"info" => %{"participants" => []}}, nil) ==
               {:error, :invalid_match}
    end

    test "falls back to the match participantId and ignores EVOLVE level ups" do
      game = %PlayerGame{match_id: "M", puuid: "P"}
      raw = %{"info" => %{"participants" => [%{"puuid" => "P", "participantId" => 3}]}}

      timeline = %{
        "info" => %{
          "frames" => [
            %{
              "events" => [
                %{
                  "type" => "SKILL_LEVEL_UP",
                  "participantId" => 3,
                  "skillSlot" => 2,
                  "timestamp" => 2
                },
                %{
                  "type" => "SKILL_LEVEL_UP",
                  "participantId" => 3,
                  "skillSlot" => 1,
                  "levelUpType" => "EVOLVE",
                  "timestamp" => 3
                },
                %{
                  "type" => "SKILL_LEVEL_UP",
                  "participantId" => 3,
                  "skillSlot" => 3,
                  "timestamp" => 1
                },
                %{"type" => "ITEM_PURCHASED", "participantId" => 4, "itemId" => 1001}
              ]
            }
          ]
        }
      }

      assert {:ok, %{skill_order: ["E", "W"], item_purchases: []}} =
               Core.derive(game, raw, timeline)
    end
  end

  describe "skill_max_order/1" do
    test "maxed skills first, then by points, then by who got there first" do
      assert Core.skill_max_order(~w(Q W E Q Q R Q E Q E R E E W W)) == ~w(Q E W)
      assert Core.skill_max_order(~w(E Q W E E R E E Q Q)) == ~w(E Q W)
      assert Core.skill_max_order(~w(Q W E W Q)) == ~w(W Q E)
      assert Core.skill_max_order(~w(R)) == []
      assert Core.skill_max_order([]) == []
    end
  end

  test "missing_games/2 drops remakes and derived matches" do
    games = [
      %PlayerGame{match_id: "A", puuid: "P"},
      %PlayerGame{match_id: "B", puuid: "P", remake: true},
      %PlayerGame{match_id: "C", puuid: "P"}
    ]

    assert games |> Core.missing_games(MapSet.new(["C"])) |> Enum.map(& &1.match_id) == ["A"]
    assert games |> Core.missing_games([]) |> Enum.map(& &1.match_id) == ["A", "C"]
  end

  test "derive_all/3 skips games without raw match" do
    {game1, raw1, timeline1} = fixture_game(1)
    {game2, raw2, _timeline2} = fixture_game(2)
    missing = %PlayerGame{match_id: "EUW1_X", puuid: "PUUID-ME"}

    builds =
      Core.derive_all(
        [game1, game2, missing],
        %{game1.match_id => raw1, game2.match_id => raw2},
        %{game1.match_id => timeline1}
      )

    assert Enum.map(builds, & &1.match_id) == ["EUW1_7000000001", "EUW1_7000000002"]
    assert Enum.at(builds, 1).skill_order == []
  end
end
