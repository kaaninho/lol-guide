defmodule ElixirLolCode.Matches.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Matches.{Core, PlayerGame}

  @fixtures Path.expand("../../support/fixtures/riot", __DIR__)
  @me "PUUID-ME"
  @other "PUUID-OTHER"

  defp fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()
  defp match_fixture(n), do: fixture("match_EUW1_700000000#{n}.json")
  defp timeline_fixture(n), do: fixture("timeline_EUW1_700000000#{n}.json")

  defp games!(raw_match, raw_timeline \\ nil) do
    assert {:ok, games} = Core.to_player_games(raw_match, raw_timeline, "euw1")
    games
  end

  defp game_of(games, puuid), do: Enum.find(games, &(&1.puuid == puuid))

  defp participant(puuid, team_id, position, overrides \\ %{}) do
    Map.merge(
      %{
        "puuid" => puuid,
        "riotIdGameName" => "N-" <> puuid,
        "riotIdTagline" => "T",
        "championName" => "C-" <> puuid,
        "teamId" => team_id,
        "teamPosition" => position,
        "win" => team_id == 100,
        "kills" => 1,
        "deaths" => 1,
        "assists" => 1,
        "totalDamageDealtToChampions" => 1000
      },
      overrides
    )
  end

  defp raw_match(participants, info_overrides \\ %{}) do
    %{
      "metadata" => %{"matchId" => "EUW1_1"},
      "info" =>
        Map.merge(
          %{
            "gameCreation" => 1_765_538_095_000,
            "gameDuration" => 1800,
            "gameEndTimestamp" => 1_765_540_000_000,
            "gameVersion" => "16.24.712.3456",
            "queueId" => 420,
            "participants" => participants
          },
          info_overrides
        )
    }
  end

  defp frame(timestamp, participant_frames, events \\ []) do
    %{
      "timestamp" => timestamp,
      "participantFrames" =>
        Map.new(participant_frames, fn {id, gold, cs, xp} ->
          {Integer.to_string(id),
           %{
             "participantId" => id,
             "totalGold" => gold,
             "minionsKilled" => cs,
             "jungleMinionsKilled" => 0,
             "xp" => xp
           }}
        end),
      "events" => events
    }
  end

  defp timeline(frames, participants \\ nil) do
    info = %{"frames" => frames}
    info = if participants, do: Map.put(info, "participants", participants), else: info
    %{"info" => info}
  end

  describe "patch/1" do
    test "keeps major.minor" do
      assert Core.patch("16.24.712.3456") == "16.24"
      assert Core.patch("16.24.1") == "16.24"
      assert Core.patch("16.24") == "16.24"
    end

    test "nil or invalid → nil" do
      assert Core.patch(nil) == nil
      assert Core.patch("") == nil
      assert Core.patch("16") == nil
      assert Core.patch("abc.def") == nil
      assert Core.patch(42) == nil
    end
  end

  describe "to_player_games/3 with fixture match 1 (timeline)" do
    setup do
      games = games!(match_fixture(1), timeline_fixture(1))
      %{games: games, me: game_of(games, @me), other: game_of(games, @other)}
    end

    test "one PlayerGame per participant", %{games: games} do
      assert length(games) == 2
      assert Enum.all?(games, &match?(%PlayerGame{match_id: "EUW1_7000000001"}, &1))
    end

    test "scalar fields", %{me: me} do
      assert me.game_name == "P-PUUID-ME"
      assert me.tag_line == "EUW"
      assert me.platform == "euw1"
      assert me.queue_id == 420
      assert me.patch == "16.24"
      assert me.started_at == DateTime.from_unix!(1_765_538_095_000, :millisecond)
      assert me.ended_at == DateTime.from_unix!(1_765_540_000_000, :millisecond)
      assert me.duration_seconds == 1845
      assert me.team_id == 100
      assert me.team_position == "MIDDLE"
      assert me.champion_name == "Ahri"
      assert me.win == true
      assert {me.kills, me.deaths, me.assists} == {8, 2, 11}
      assert me.cs == 202
      assert me.gold == 12_450
      assert me.champion_damage == 24_100
      assert me.damage_share == 0.31
      assert me.kill_participation == 0.63
      assert me.vision_score == 31
      assert me.remake == false
      assert me.first_blood == true
      assert {me.dragon_takedowns, me.baron_takedowns} == {2, 1}
      assert {me.herald_takedowns, me.turret_takedowns} == {0, 3}
    end

    test "lane opponent, allies and enemies", %{me: me, other: other} do
      assert me.opponent_puuid == @other
      assert me.opponent_champion_name == "Zed"
      assert other.opponent_puuid == @me
      assert me.allies == []

      assert me.enemies == [
               %{
                 puuid: @other,
                 game_name: "P-PUUID-OTHER",
                 champion_name: "Zed",
                 team_position: "MIDDLE"
               }
             ]
    end

    test "timeline diffs @10/@15 and deaths before 15", %{me: me, other: other} do
      assert {me.gold_diff_at_10, me.cs_diff_at_10, me.xp_diff_at_10} == {600, 12, 400}
      assert {me.gold_diff_at_15, me.cs_diff_at_15, me.xp_diff_at_15} == {1200, 20, 700}
      assert me.deaths_before_15 == 1

      assert {other.gold_diff_at_10, other.cs_diff_at_10, other.xp_diff_at_10} ==
               {-600, -12, -400}

      assert other.deaths_before_15 == 2
    end
  end

  test "fixture match 2: negative diffs and first blood assist" do
    me = match_fixture(2) |> games!(timeline_fixture(2)) |> game_of(@me)

    assert {me.gold_diff_at_10, me.cs_diff_at_10, me.xp_diff_at_10} == {-450, -12, -400}
    assert {me.gold_diff_at_15, me.cs_diff_at_15, me.xp_diff_at_15} == {-900, -20, -800}
    assert me.deaths_before_15 == 2
    assert me.first_blood == true
    assert me.win == false
    assert me.opponent_champion_name == "Syndra"
  end

  test "fixture match 3: remake in flex without timeline" do
    me = match_fixture(3) |> games!(nil) |> game_of(@me)

    assert me.remake == true
    assert me.queue_id == 440
    assert me.duration_seconds == 200
    assert me.opponent_puuid == @other

    for field <- ~w(gold_diff_at_10 gold_diff_at_15 cs_diff_at_10 cs_diff_at_15
                    xp_diff_at_10 xp_diff_at_15 deaths_before_15)a do
      assert Map.fetch!(me, field) == nil
    end
  end

  test "fixture timeline is ignored for fields of the match itself" do
    assert games!(match_fixture(1), nil) |> game_of(@me) |> Map.get(:cs) == 202
  end

  describe "invalid input" do
    test "missing info or participants" do
      assert Core.to_player_games(%{}, nil, "euw1") == {:error, :invalid_match}
      assert Core.to_player_games(%{"info" => nil}, nil, "euw1") == {:error, :invalid_match}
      assert Core.to_player_games(%{"info" => %{}}, nil, "euw1") == {:error, :invalid_match}

      assert Core.to_player_games(%{"info" => %{"participants" => []}}, nil, "euw1") ==
               {:error, :invalid_match}

      assert Core.to_player_games(nil, nil, "euw1") == {:error, :invalid_match}
    end

    test "participants without puuid are skipped" do
      games = games!(raw_match([participant("A", 100, "TOP"), %{"kills" => 3}, "junk"]))
      assert Enum.map(games, & &1.puuid) == ["A"]
    end
  end

  describe "fallbacks" do
    test "summonerName, gameStartTimestamp, ms duration of old matches, no challenges" do
      p =
        participant("A", 100, "TOP", %{"riotIdGameName" => nil, "summonerName" => "Old"})
        |> Map.delete("riotIdTagline")

      raw =
        raw_match([p], %{
          "gameStartTimestamp" => 1_000_000,
          "gameDuration" => 1_200_500,
          "gameEndTimestamp" => nil
        })

      [game] = games!(raw)
      assert game.game_name == "Old"
      assert game.tag_line == nil
      assert game.started_at == DateTime.from_unix!(1_000_000, :millisecond)
      assert game.duration_seconds == 1200
      assert game.ended_at == DateTime.from_unix!(1_000_000 + 1_200_000, :millisecond)
      assert game.first_blood == false
      assert {game.dragon_takedowns, game.baron_takedowns} == {0, 0}
      assert {game.herald_takedowns, game.turret_takedowns} == {0, 0}
    end

    test "damage share and kill participation computed from team totals" do
      a = participant("A", 100, "TOP", %{"kills" => 3, "assists" => 1})

      b =
        participant("B", 100, "JUNGLE", %{
          "kills" => 5,
          "assists" => 0,
          "totalDamageDealtToChampions" => 3000
        })

      c = participant("C", 200, "TOP", %{"kills" => 0, "assists" => 0})

      games = games!(raw_match([a, b, c]))
      game_a = game_of(games, "A")
      assert game_a.damage_share == 0.25
      assert game_a.kill_participation == 0.5
      # Team 200 hat 0 Kills → Kill-Beteiligung nicht definiert.
      assert game_of(games, "C").kill_participation == nil
      assert game_of(games, "C").damage_share == 1.0
    end

    test "metadata missing → match id from platformId and gameId" do
      raw =
        raw_match([participant("A", 100, "TOP")])
        |> Map.delete("metadata")
        |> put_in(["info", "platformId"], "EUW1")
        |> put_in(["info", "gameId"], 42)

      assert [%PlayerGame{match_id: "EUW1_42"}] = games!(raw)
    end
  end

  describe "teams and lane opponents" do
    setup do
      participants =
        for {pos, i} <- Enum.with_index(~w(TOP JUNGLE MIDDLE BOTTOM UTILITY)),
            team <- [100, 200] do
          participant("#{team}-#{pos}", team, pos, %{
            "participantId" => i * 2 + div(team, 200) + 1
          })
        end

      %{participants: participants}
    end

    test "allies exclude self, enemies are the whole other team", %{participants: participants} do
      games = games!(raw_match(participants))
      assert length(games) == 10
      mid = game_of(games, "100-MIDDLE")

      assert length(mid.allies) == 4
      refute Enum.any?(mid.allies, &(&1.puuid == "100-MIDDLE"))
      assert Enum.all?(mid.allies, &String.starts_with?(&1.puuid, "100-"))
      assert length(mid.enemies) == 5
      assert Enum.all?(mid.enemies, &String.starts_with?(&1.puuid, "200-"))
      assert mid.opponent_puuid == "200-MIDDLE"
      assert mid.opponent_champion_name == "C-200-MIDDLE"
    end

    test "no positions (ARAM) → no opponent" do
      participants = [participant("A", 100, ""), participant("B", 200, "")]
      frames = [frame(600_000, [{1, 100, 1, 1}, {2, 50, 0, 0}])]
      ids = [%{"participantId" => 1, "puuid" => "A"}, %{"participantId" => 2, "puuid" => "B"}]

      games = games!(raw_match(participants), timeline(frames, ids))

      for game <- games do
        assert game.opponent_puuid == nil
        assert game.opponent_champion_name == nil
        assert game.gold_diff_at_10 == nil
        assert game.deaths_before_15 == 0
      end
    end

    test "ambiguous positions → no opponent" do
      participants = [
        participant("A", 100, "MIDDLE"),
        participant("B", 200, "MIDDLE"),
        participant("C", 200, "MIDDLE")
      ]

      games = games!(raw_match(participants))
      assert game_of(games, "A").opponent_puuid == nil
      # B und C haben je genau einen Gegner auf MIDDLE.
      assert game_of(games, "B").opponent_puuid == "A"
    end
  end

  describe "timeline edge cases" do
    setup do
      participants = [
        participant("A", 100, "MIDDLE", %{"participantId" => 1}),
        participant("B", 200, "MIDDLE", %{"participantId" => 2})
      ]

      %{participants: participants}
    end

    test "participant ids fall back to match participants", %{participants: participants} do
      frames = [frame(600_000, [{1, 1000, 50, 4000}, {2, 900, 40, 3500}])]
      a = participants |> raw_match() |> games!(timeline(frames)) |> game_of("A")
      assert {a.gold_diff_at_10, a.cs_diff_at_10, a.xp_diff_at_10} == {100, 10, 500}
    end

    test "timeline participant ids win over match ids", %{participants: participants} do
      frames = [frame(600_000, [{1, 1000, 50, 4000}, {2, 900, 40, 3500}])]
      ids = [%{"participantId" => 2, "puuid" => "A"}, %{"participantId" => 1, "puuid" => "B"}]
      a = participants |> raw_match() |> games!(timeline(frames, ids)) |> game_of("A")
      assert a.gold_diff_at_10 == -100
    end

    test "uses last frame within tolerance", %{participants: participants} do
      frames = [
        frame(0, [{1, 500, 0, 0}, {2, 500, 0, 0}]),
        frame(570_000, [{1, 1000, 0, 0}, {2, 900, 0, 0}]),
        frame(629_000, [{1, 1100, 0, 0}, {2, 900, 0, 0}]),
        frame(631_000, [{1, 9999, 0, 0}, {2, 0, 0, 0}])
      ]

      # Reihenfolge in der Eingabe egal.
      a =
        participants
        |> raw_match()
        |> games!(timeline(Enum.reverse(frames)))
        |> game_of("A")

      assert a.gold_diff_at_10 == 200
      # Minute 15 → letzter Frame ≤ 930_000.
      assert a.gold_diff_at_15 == 9999
    end

    test "short game → diffs nil but deaths counted", %{participants: participants} do
      frames = [
        frame(600_000, [{1, 1000, 0, 0}, {2, 900, 0, 0}], [
          %{"type" => "CHAMPION_KILL", "timestamp" => 300_000, "victimId" => 1, "killerId" => 2}
        ])
      ]

      raw = raw_match(participants, %{"gameDuration" => 840})
      a = raw |> games!(timeline(frames)) |> game_of("A")

      assert a.gold_diff_at_10 == 100
      assert a.gold_diff_at_15 == nil
      assert a.cs_diff_at_15 == nil
      assert a.deaths_before_15 == 1

      b = raw_match(participants, %{"gameDuration" => 590}) |> games!(timeline(frames))
      assert game_of(b, "A").gold_diff_at_10 == nil
    end

    test "deaths only before minute 15 and only own deaths", %{participants: participants} do
      kill = fn ts, victim ->
        %{"type" => "CHAMPION_KILL", "timestamp" => ts, "victimId" => victim}
      end

      frames = [
        frame(900_000, [{1, 0, 0, 0}, {2, 0, 0, 0}], [
          kill.(100_000, 1),
          kill.(899_999, 1),
          kill.(900_000, 1),
          kill.(500_000, 2),
          %{"type" => "WARD_PLACED", "timestamp" => 1, "victimId" => 1}
        ])
      ]

      games = participants |> raw_match() |> games!(timeline(frames))
      assert game_of(games, "A").deaths_before_15 == 2
      assert game_of(games, "B").deaths_before_15 == 1
    end

    test "missing participant frame → diffs nil", %{participants: participants} do
      frames = [frame(600_000, [{1, 1000, 0, 0}])]
      a = participants |> raw_match() |> games!(timeline(frames)) |> game_of("A")
      assert a.gold_diff_at_10 == nil
      assert a.deaths_before_15 == 0
    end

    test "timeline without frames is treated like no timeline", %{participants: participants} do
      a = participants |> raw_match() |> games!(%{"info" => %{}}) |> game_of("A")
      assert a.deaths_before_15 == nil
      assert a.gold_diff_at_10 == nil
    end
  end
end
