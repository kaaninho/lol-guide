defmodule ElixirLolCode.Matchups.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsUiFixtures, only: [player_game: 2]
  import ElixirLolCode.LaneDetailsFixtures, only: [lane_game: 2]

  alias ElixirLolCode.Adapters.GameDataFake
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.LiveGame.{EnemyMatchup, Game, Participant, Record}
  alias ElixirLolCode.Matchups.{Card, Core, Opponent}
  alias ElixirLolCode.StaticData.Core, as: StaticCore

  @names %{"Ahri" => "Ahri", "Zed" => "Zed", "Lux" => "Lux", "MonkeyKing" => "Wukong"}

  setup_all do
    {:ok, items} = GameDataFake.items("16.24.1")
    {:ok, runes} = GameDataFake.runes("16.24.1")
    {:ok, spells} = GameDataFake.summoner_spells("16.24.1")

    %{
      catalogs: %{
        items: StaticCore.items_from_item_json(items),
        runes: StaticCore.runes_from_json(runes),
        spells: StaticCore.spells_from_json(spells)
      }
    }
  end

  defp build(n, attrs) do
    struct!(
      %PlayerBuild{
        match_id: "EUW1_#{n}",
        puuid: "PUUID-ME",
        champion_name: "Ahri",
        opponent_champion_name: "Zed",
        win: true,
        patch: "16.24",
        keystone: 8112,
        primary_style: 8100,
        secondary_style: 8200,
        summoner_spells: [4, 14],
        item_purchases: [1056, 3020, 4645, 3157, 3089],
        skill_order: ~w(Q W E Q Q R)
      },
      attrs
    )
  end

  defp card(input), do: Core.card(Map.merge(%{champion_names: @names}, input))

  describe "opponents/1, default_opponent/1, select_opponent/2" do
    defp enemy(champion_id, name, likely?) do
      %EnemyMatchup{
        enemy: %Participant{team_id: 200, champion_id: champion_id, champion_name: name},
        likely_lane_opponent?: likely?
      }
    end

    test "lists the known enemy champions and the likely lane opponent" do
      game = %Game{
        game_id: 1,
        enemy_matchups: [
          enemy("Zed", "Zed", false),
          enemy(nil, "Champion 950", false),
          enemy("MonkeyKing", "Wukong", true),
          enemy("Zed", "Zed", false)
        ]
      }

      opponents = Core.opponents(game)

      assert [
               %Opponent{champion_id: "Zed", champion_name: "Zed", likely?: false},
               %Opponent{champion_id: "MonkeyKing", champion_name: "Wukong", likely?: true}
             ] = opponents

      assert Core.default_opponent(opponents) == "MonkeyKing"
      assert Core.select_opponent(opponents, "Zed") == "Zed"
      assert Core.select_opponent(opponents, "Lux") == nil
      assert Core.select_opponent(opponents, nil) == nil
    end

    test "no lane opponent and no enemies" do
      game = %Game{game_id: 1, enemy_matchups: [enemy("Zed", "Zed", false)]}
      assert Core.default_opponent(Core.opponents(game)) == nil
      assert Core.opponents(%Game{game_id: 1}) == []
      assert Core.default_opponent([]) == nil
    end
  end

  describe "card/1 records and sample size" do
    test "matchup, champion and opponent records without remakes" do
      games = [
        player_game(1, []),
        player_game(2, win: false, gold_diff_at_15: -100),
        player_game(3, opponent_champion_name: "Lux"),
        player_game(4, champion_name: "Lux", win: false),
        player_game(5, remake: true)
      ]

      card = card(%{champion: "Ahri", opponent: "Zed", games: games})

      assert %Card{champion_label: "Ahri", opponent_label: "Zed", meta: nil} = card

      assert card.record == %Record{
               games: 2,
               wins: 1,
               losses: 1,
               win_rate: 50.0,
               avg_gold_diff_at_15: 100,
               gold_diff_games: 2
             }

      assert %Record{games: 3, wins: 2} = card.champion_record
      assert %Record{games: 3, wins: 1, win_rate: 33.3} = card.opponent_record
      assert card.sample == :small
      assert card.scope == :matchup
      assert card.scope_games == 2
    end

    test "solid sample from min_games on, champion ids ignore case" do
      games = for n <- 1..5, do: player_game(n, opponent_champion_name: "monkeyking")

      card = card(%{champion: "Ahri", opponent: "MonkeyKing", games: games})
      assert card.sample == :solid
      assert card.record.games == 5
      assert card.opponent_label == "Wukong"

      assert card(%{champion: "Ahri", opponent: "MonkeyKing", games: games, min_games: 6}).sample ==
               :small
    end

    test "never played matchup falls back to the own champion" do
      games = [player_game(1, opponent_champion_name: "Lux"), player_game(2, [])]

      card = card(%{champion: "Ahri", opponent: "MonkeyKing", games: games})

      assert card.sample == :none
      assert card.record.games == 0
      assert card.scope == :champion
      assert card.scope_games == 2
      assert card.champion_record.games == 2
      assert card.opponent_record.games == 0
      assert card.lane.games == 2
    end

    test "without any games of the own champion there is nothing to aggregate" do
      card = card(%{champion: "Ahri", opponent: "Zed", games: [], lane_games: [], builds: []})

      assert card.sample == :none
      assert card.scope == :none
      assert card.scope_games == 0
      assert card.lane.gold.at_10 == nil
      assert card.deaths.top_minutes == []
      assert card.build.keystones == []
      assert card.tips == []
    end
  end

  describe "card/1 lane, deaths and tips" do
    test "averages the diffs at 10 and 15 from the stored games" do
      games = [
        player_game(1, gold_diff_at_10: 100, cs_diff_at_10: 4, xp_diff_at_15: 200),
        player_game(2, gold_diff_at_10: -300, cs_diff_at_10: nil, xp_diff_at_15: 101),
        player_game(3, gold_diff_at_10: nil, gold_diff_at_15: nil, cs_diff_at_10: nil)
      ]

      %Card{lane: lane} = card(%{champion: "Ahri", opponent: "Zed", games: games})

      assert lane.gold == %{at_10: -100.0, at_15: 300.0}
      assert lane.cs.at_10 == 4.0
      assert lane.xp.at_15 == 140.3
      assert lane.games == 2
    end

    test "top death minutes, gank share, avg deaths and lane tips of the matchup" do
      games = for n <- 1..5, do: player_game(n, deaths_before_15: 2)

      lane_games =
        for n <- 1..5 do
          lane_game(n, deaths: [{6, 2}, {7, 1}], gold_diffs: List.duplicate(-200, 15))
        end ++
          [lane_game(9, opponent_champion_name: "Lux", deaths: [{3, 1}])]

      card = card(%{champion: "Ahri", opponent: "Zed", games: games, lane_games: lane_games})

      assert card.deaths.top_minutes == [%{minute: 6, deaths: 5}, %{minute: 7, deaths: 5}]
      assert card.deaths.gank_share == 50.0
      assert card.deaths.deaths_total == 10
      assert card.deaths.lane_games == 5
      assert card.deaths.avg_before_15 == 2.0

      assert length(card.tips) <= 3
      assert Enum.any?(card.tips, &(&1.kind == :death_window))
      assert Enum.all?(card.tips, &(&1.text =~ "gegen Zed"))
    end

    test "fallback tips refer to the own champion; lane games match ignoring case" do
      games = for n <- 1..5, do: player_game(n, opponent_champion_name: "Lux")

      lane_games =
        for n <- 1..5,
            do:
              lane_game(n,
                champion_name: "AHRI",
                opponent_champion_name: "Lux",
                deaths: [{4, 1}, {5, 1}]
              )

      card = card(%{champion: "Ahri", opponent: "Zed", games: games, lane_games: lane_games})

      assert card.scope == :champion
      assert card.deaths.lane_games == 5
      assert card.deaths.top_minutes == [%{minute: 4, deaths: 5}, %{minute: 5, deaths: 5}]
      assert card.tips != []
      assert Enum.all?(card.tips, &(&1.text =~ "mit Ahri"))
    end

    test "no lane tips below the lane minimum, avg deaths from lane details as fallback" do
      games = [player_game(1, deaths_before_15: nil)]
      lane_games = [lane_game(1, deaths: [{2, 1}, {3, 3}, {4, 1}])]

      card = card(%{champion: "Ahri", opponent: "Zed", games: games, lane_games: lane_games})

      assert card.tips == []
      assert card.deaths.avg_before_15 == 3.0

      assert card.deaths.top_minutes == [
               %{minute: 2, deaths: 1},
               %{minute: 3, deaths: 1},
               %{minute: 4, deaths: 1}
             ]
    end
  end

  describe "card/1 builds" do
    test "best keystones, spells and items of the matchup with win rate", %{catalogs: catalogs} do
      games = for n <- 1..4, do: player_game(n, [])

      builds = [
        build(1, win: false, summoner_spells: [4, 12]),
        build(2, keystone: 8229, summoner_spells: [14, 4]),
        build(3, keystone: 8229),
        build(4, opponent_champion_name: "Lux", keystone: 8010),
        build(5, champion_name: "Lux", keystone: 8351)
      ]

      card =
        card(
          Map.merge(catalogs, %{champion: "Ahri", opponent: "Zed", games: games, builds: builds})
        )

      assert card.build.games == 3
      assert Enum.map(card.build.keystones, & &1.label) == ["Arkaner Komet", "Elektrokution"]
      assert [%{key: [4, 14], games: 2}, %{key: [4, 12], games: 1}] = card.build.summoner_spells
      assert [%{label: "Schattenflamme", games: 3, win_rate: 66.7}] = card.build.first_items

      assert [%{key: [4645, 3157, 3089], low_sample: false}] = card.build.item_cores
    end

    test "fallback uses all builds of the own champion", %{catalogs: catalogs} do
      games = [player_game(1, opponent_champion_name: "Lux")]
      builds = [build(1, opponent_champion_name: "Lux"), build(2, champion_name: "Lux")]

      card =
        card(
          Map.merge(catalogs, %{
            champion: "Ahri",
            opponent: "MonkeyKing",
            games: games,
            builds: builds
          })
        )

      assert card.scope == :champion
      assert card.build.games == 1
      assert [%{label: "Elektrokution", low_sample: true}] = card.build.keystones
    end
  end
end
