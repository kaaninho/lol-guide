defmodule ElixirLolCode.LiveGame.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Adapters.{GameDataFake, RiotFake}
  alias ElixirLolCode.Champions.Core, as: Champions
  alias ElixirLolCode.LiveGame.{Core, EnemyMatchup, Game, Participant, Record, Spell}

  @now ~U[2025-12-14 08:23:20Z]

  setup do
    {:ok, raw_game} = RiotFake.fixture("active_game_PUUID-ME.json")
    {:ok, league} = RiotFake.fixture("league_entries.json")
    {:ok, masteries} = RiotFake.fixture("champion_masteries.json")
    {:ok, champion_json} = GameDataFake.champions("16.24.1")

    puuids = Core.puuids(raw_game)

    input = %{
      puuid: "PUUID-ME",
      platform: "euw1",
      raw_game: raw_game,
      ranks:
        Map.new(puuids, &{&1, {:ok, league}})
        |> Map.put("PUUID-RANK-BROKEN", {:error, {:http_error, 500}})
        |> Map.put("PUUID-UNRANKED", {:ok, []}),
      masteries:
        Map.new(puuids, &{&1, {:ok, masteries}})
        |> Map.put("PUUID-MASTERY-BROKEN", {:error, :rate_limited}),
      ids_by_key: Champions.ids_by_key(champion_json),
      names: Champions.names_from_champion_json(champion_json),
      games: [],
      now: @now
    }

    %{input: input, raw_game: raw_game}
  end

  defp build!(input) do
    assert {:ok, %Game{} = game} = Core.build(input)
    game
  end

  defp matchup(game, champion_id),
    do: Enum.find(game.enemy_matchups, &(&1.enemy.champion_id == champion_id))

  test "puuids/1 lists human participants in order" do
    raw = %{
      "participants" => [
        %{"puuid" => "A", "teamId" => 100},
        %{"puuid" => nil, "teamId" => 100, "bot" => true},
        %{"puuid" => "B", "teamId" => 200, "bot" => true},
        %{"puuid" => "C", "teamId" => 200}
      ]
    }

    assert Core.puuids(raw) == ["A", "C"]
    assert Core.puuids(%{}) == []
  end

  test "build/1 rejects JSON without participants" do
    assert Core.build(%{puuid: "x", raw_game: %{"gameId" => 1}}) == {:error, :invalid_game}
    assert Core.build(%{}) == {:error, :invalid_game}
  end

  describe "build/1 game data" do
    test "queue, timing and own team first", %{input: input} do
      game = build!(input)

      assert game.game_id == 7_000_000_099
      assert game.queue_id == 420
      assert game.queue_name == "Ranked Solo/Duo"
      assert game.started_at == ~U[2025-12-14 08:13:20Z]
      assert game.duration_seconds == 600

      assert [%{team_id: 100, side: :blue, mine?: true}, %{team_id: 200, mine?: false}] =
               game.teams

      assert Enum.all?(game.teams, &(length(&1.participants) == 5))
    end

    test "loading game (gameStartTime 0) falls back to gameLength", %{input: input} do
      raw = Map.merge(input.raw_game, %{"gameStartTime" => 0, "gameLength" => 0})
      game = build!(%{input | raw_game: raw})
      assert game.started_at == nil
      assert game.duration_seconds == 0
    end

    test "unknown queues fall back to the game mode" do
      assert Core.queue_name(9999, "CHERRY") == "CHERRY"
      assert Core.queue_name(nil) == "Andere"
      assert Core.queue_name(450) == "ARAM"
    end

    test "participants: champion via key map, riot id, spells, me", %{input: input} do
      game = build!(input)

      assert %Participant{
               me?: true,
               champion_id: "Ahri",
               champion_name: "Ahri",
               game_name: "Faker Fan",
               tag_line: "EUW",
               smite?: false,
               spells: [
                 %Spell{id: 4, name: "Blitz", image: "SummonerFlash"},
                 %Spell{id: 14, name: "Entzünden", image: "SummonerDot"}
               ]
             } = game.me

      enemies = Enum.find(game.teams, &(not &1.mine?)).participants

      assert Enum.map(enemies, & &1.champion_name) == [
               "Zed",
               "Wukong",
               "Cho'Gath",
               "Lux",
               "Champion 950"
             ]

      assert %Participant{champion_id: nil, champion_key: 950} = List.last(enemies)
      assert Enum.find(enemies, &(&1.champion_id == "MonkeyKing")).smite?
    end

    test "unknown spells have no image" do
      assert %Spell{id: 99, name: "Zauber 99", image: nil} = Core.spell(99)
    end

    test "riot ids are split at the last #" do
      raw = %{
        "participants" => [
          %{"puuid" => "ME", "teamId" => 100, "championId" => 103, "riotId" => "A#B#EUW"},
          %{"puuid" => "X", "teamId" => 200, "championId" => 1, "riotId" => nil}
        ]
      }

      game = build!(%{puuid: "ME", raw_game: raw})
      assert %{game_name: "A#B", tag_line: "EUW"} = game.me
      assert [%{enemy: %{game_name: nil, champion_name: "Champion 1"}}] = game.enemy_matchups
    end
  end

  describe "build/1 ranks and masteries (partial results)" do
    test "solo rank, unranked and failed lookups", %{input: input} do
      game = build!(input)
      players = Enum.flat_map(game.teams, & &1.participants)
      by_puuid = Map.new(players, &{&1.puuid, &1})

      assert %{rank_status: :ok, solo_rank: %{tier: "GOLD", rank: "II", win_rate: 54.0}} =
               by_puuid["PUUID-ME"]

      assert %{rank_status: :ok, solo_rank: nil} = by_puuid["PUUID-UNRANKED"]
      assert %{rank_status: :error, solo_rank: nil} = by_puuid["PUUID-RANK-BROKEN"]
    end

    test "top 3 masteries with mapped champions", %{input: input} do
      game = build!(input)

      assert [
               %{champion_id: "Ahri", champion_name: "Ahri", level: 12, points: 245_310},
               %{champion_id: "Lux"},
               %{champion_id: "Zed"}
             ] = game.me.masteries

      broken =
        game.teams
        |> Enum.flat_map(& &1.participants)
        |> Enum.find(&(&1.puuid == "PUUID-MASTERY-BROKEN"))

      assert %{mastery_status: :error, masteries: []} = broken
    end

    test "missing lookups are :skipped", %{input: input} do
      game = build!(%{input | ranks: %{}, masteries: %{}})
      assert %{rank_status: :skipped, mastery_status: :skipped} = game.me
    end
  end

  describe "record/3" do
    test "counts wins/losses, ignores remakes, averages gold diff @15" do
      games = [
        game(
          champion_name: "Ahri",
          opponent_champion_name: "Zed",
          win: true,
          gold_diff_at_15: 300
        ),
        game(
          champion_name: "Ahri",
          opponent_champion_name: "zed",
          win: false,
          gold_diff_at_15: -100
        ),
        game(champion_name: "Lux", opponent_champion_name: "Zed", win: false),
        game(champion_name: "Ahri", opponent_champion_name: "Zed", win: false, remake: true),
        game(champion_name: "Ahri", opponent_champion_name: "Lux", win: true)
      ]

      assert %Record{
               games: 3,
               wins: 1,
               losses: 2,
               win_rate: 33.3,
               avg_gold_diff_at_15: 100,
               gold_diff_games: 2
             } =
               Core.record(games, "Zed")

      assert %Record{games: 2, wins: 1, win_rate: 50.0} = Core.record(games, "Zed", "Ahri")

      assert %Record{games: 0, win_rate: +0.0, avg_gold_diff_at_15: nil} =
               Core.record(games, "Garen")

      assert Core.record(games, nil) == %Record{}
    end
  end

  describe "enemy matchups and lane opponent heuristic" do
    test "records per enemy and the most played matchup with my champion", %{input: input} do
      games = [
        game(
          champion_name: "Ahri",
          opponent_champion_name: "Zed",
          win: true,
          gold_diff_at_15: 250
        ),
        game(champion_name: "Ahri", opponent_champion_name: "Zed", win: true),
        game(champion_name: "Lux", opponent_champion_name: "Zed", win: false),
        game(champion_name: "Ahri", opponent_champion_name: "Lux", win: false),
        # Jungler (Smite) wird nie als Lane-Gegner eines Nicht-Junglers markiert
        game(champion_name: "Ahri", opponent_champion_name: "MonkeyKing", win: false),
        game(champion_name: "Ahri", opponent_champion_name: "MonkeyKing", win: false),
        game(champion_name: "Ahri", opponent_champion_name: "MonkeyKing", win: false)
      ]

      game = build!(%{input | games: games})

      assert length(game.enemy_matchups) == 5
      assert game.lane_heuristic == :history

      assert %EnemyMatchup{
               likely_lane_opponent?: true,
               vs_champion: %Record{games: 3, wins: 2},
               with_my_champion: %Record{
                 games: 2,
                 wins: 2,
                 win_rate: 100.0,
                 avg_gold_diff_at_15: 250
               }
             } = matchup(game, "Zed")

      assert %EnemyMatchup{likely_lane_opponent?: false, with_my_champion: %Record{games: 1}} =
               matchup(game, "Lux")

      assert %EnemyMatchup{likely_lane_opponent?: false} = matchup(game, "MonkeyKing")
      assert Enum.count(game.enemy_matchups, & &1.likely_lane_opponent?) == 1
    end

    test "no history → no lane opponent", %{input: input} do
      game = build!(input)
      assert game.lane_heuristic == nil
      refute Enum.any?(game.enemy_matchups, & &1.likely_lane_opponent?)
    end

    test "a tie is not resolved by guessing", %{input: input} do
      games = [
        game(champion_name: "Ahri", opponent_champion_name: "Zed"),
        game(champion_name: "Ahri", opponent_champion_name: "Lux")
      ]

      assert build!(%{input | games: games}).lane_heuristic == nil
    end

    test "smite vs smite marks the enemy jungler", %{input: input} do
      me = %Participant{team_id: 100, puuid: "ME", champion_id: "LeeSin", smite?: true}
      jungler = %Participant{team_id: 200, puuid: "J", champion_id: "MonkeyKing", smite?: true}
      laner = %Participant{team_id: 200, puuid: "L", champion_id: "Zed"}

      assert Core.lane_opponent(me, [laner, jungler], []) == {"J", :smite}
      assert Core.lane_opponent(me, [laner], []) == {nil, nil}
      assert Core.lane_opponent(me, [jungler, %{jungler | puuid: "J2"}], []) == {nil, nil}
      assert Core.lane_opponent(nil, [laner], []) == {nil, nil}

      # im Fixture hat das eigene Team den Lee-Sin-Jungler; aus dessen Sicht:
      game = build!(%{input | puuid: "PUUID-ALLY-JGL"})
      assert game.lane_heuristic == :smite

      assert [%{enemy: %{champion_id: "MonkeyKing"}}] =
               Enum.filter(game.enemy_matchups, & &1.likely_lane_opponent?)
    end

    test "player not in the participant list → no matchups", %{input: input} do
      game = build!(%{input | puuid: "SOMEONE-ELSE"})
      assert game.me == nil
      assert game.enemy_matchups == []
      assert Enum.map(game.teams, & &1.team_id) == [100, 200]
    end
  end
end
