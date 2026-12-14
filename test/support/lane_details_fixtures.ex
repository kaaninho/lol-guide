defmodule ElixirLolCode.LaneDetailsFixtures do
  @moduledoc """
  Testhilfen für die Lane-Phase: PlayerGames, synthetische Timelines und LaneGames.

  Synthetische Timelines nutzen die participantIds 1 = PUUID-ME (Ahri),
  2 = PUUID-OPP (Zed, Lane-Gegner), 3 = PUUID-EJGL (Elise, gegnerischer Jungler).
  """

  alias ElixirLolCode.LaneDetails.LaneGame
  alias ElixirLolCode.Matches.{Core, PlayerGame}

  @fixtures Path.expand("fixtures/riot", __DIR__)

  @doc "PlayerGame von `puuid` und Roh-Timeline der Riot-Fixture `n`."
  def fixture_game(n, puuid) do
    raw_match = read_fixture("match_EUW1_700000000#{n}.json")
    timeline = read_fixture("timeline_EUW1_700000000#{n}.json")
    {:ok, games} = Core.to_player_games(raw_match, timeline, "euw1")
    {Enum.find(games, &(&1.puuid == puuid)), timeline}
  end

  defp read_fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()

  @doc "PlayerGame von PUUID-ME (Ahri vs. Zed, Mid), passend zu `timeline/1`."
  def lane_player_game(attrs \\ []) do
    struct!(
      %PlayerGame{
        match_id: "EUW1_LANE",
        puuid: "PUUID-ME",
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1",
        queue_id: 420,
        patch: "16.24",
        started_at: ~U[2026-11-02 18:00:00.000Z],
        ended_at: ~U[2026-11-02 18:30:00.000Z],
        duration_seconds: 1800,
        team_id: 100,
        team_position: "MIDDLE",
        champion_name: "Ahri",
        win: true,
        opponent_puuid: "PUUID-OPP",
        opponent_champion_name: "Zed",
        allies: [
          %{
            puuid: "PUUID-JGL",
            game_name: "Jgl",
            champion_name: "LeeSin",
            team_position: "JUNGLE"
          }
        ],
        enemies: [
          %{puuid: "PUUID-OPP", game_name: "Opp", champion_name: "Zed", team_position: "MIDDLE"},
          %{
            puuid: "PUUID-EJGL",
            game_name: "EJgl",
            champion_name: "Elise",
            team_position: "JUNGLE"
          }
        ]
      },
      attrs
    )
  end

  @doc "Roh-Timeline mit den Frames `frames` (Option)."
  def timeline(opts) do
    %{
      "metadata" => %{"participants" => ["PUUID-ME", "PUUID-OPP", "PUUID-EJGL"]},
      "info" => %{
        "frameInterval" => 60_000,
        "participants" => [
          %{"participantId" => 1, "puuid" => "PUUID-ME"},
          %{"participantId" => 2, "puuid" => "PUUID-OPP"},
          %{"participantId" => 3, "puuid" => "PUUID-EJGL"}
        ],
        "frames" => Keyword.fetch!(opts, :frames)
      }
    }
  end

  @doc "Ein Frame; `me`/`opp`: `gold`, `cs`, `xp` (Default 500/0/0); `events`."
  def frame(timestamp, opts \\ []) do
    %{
      "timestamp" => timestamp,
      "participantFrames" => %{
        "1" => participant_frame(1, Keyword.get(opts, :me, [])),
        "2" => participant_frame(2, Keyword.get(opts, :opp, [])),
        "3" => participant_frame(3, [])
      },
      "events" => Keyword.get(opts, :events, [])
    }
  end

  defp participant_frame(id, values) do
    %{
      "participantId" => id,
      "totalGold" => Keyword.get(values, :gold, 500),
      "currentGold" => 0,
      "xp" => Keyword.get(values, :xp, 0),
      "level" => 1,
      "minionsKilled" => Keyword.get(values, :cs, 0),
      "jungleMinionsKilled" => 0
    }
  end

  @doc "Ein realistisches CHAMPION_KILL-Event."
  def kill_event(timestamp, opts) do
    event = %{
      "type" => "CHAMPION_KILL",
      "timestamp" => timestamp,
      "killerId" => Keyword.fetch!(opts, :killer),
      "victimId" => Keyword.fetch!(opts, :victim),
      "assistingParticipantIds" => Keyword.get(opts, :assists, []),
      "bounty" => 300,
      "shutdownBounty" => 0
    }

    case Keyword.get(opts, :position, {7000, 7000}) do
      {x, y} -> Map.put(event, "position", %{"x" => x, "y" => y})
      nil -> event
    end
  end

  @doc """
  Ein LaneGame für Aggregations-Tests. Optionen: `gold_diffs`/`cs_diffs`/`xp_diffs`
  (Liste von bis zu 15 Werten, Rest `nil`), `deaths` (Liste von `{minute, participants}`
  bzw. Death-Maps), übrige Optionen sind Struct-Felder.
  """
  def lane_game(n, opts \\ []) do
    gold = Keyword.get(opts, :gold_diffs, [])
    cs = Keyword.get(opts, :cs_diffs, [])
    xp = Keyword.get(opts, :xp_diffs, [])

    minutes =
      for m <- 1..15 do
        %{
          minute: m,
          gold: nil,
          cs: nil,
          xp: nil,
          gold_diff: Enum.at(gold, m - 1),
          cs_diff: Enum.at(cs, m - 1),
          xp_diff: Enum.at(xp, m - 1)
        }
      end

    deaths =
      opts
      |> Keyword.get(:deaths, [])
      |> Enum.map(fn
        {minute, participants} ->
          %{
            at_ms: minute * 60_000 + 30_000,
            x: 7000,
            y: 7000,
            killer_champion: "Zed",
            participants: participants
          }

        %{} = death ->
          death
      end)

    struct!(
      %LaneGame{
        match_id: "EUW1_#{n}",
        puuid: "PUUID-ME",
        champion_name: "Ahri",
        opponent_champion_name: "Zed",
        team_position: "MIDDLE",
        patch: "16.24",
        ended_at: DateTime.add(~U[2026-11-02 18:30:00.000Z], n * 3600, :second),
        win: true,
        minutes: minutes,
        deaths: deaths,
        kills: []
      },
      Keyword.drop(opts, [:gold_diffs, :cs_diffs, :xp_diffs, :deaths])
    )
  end
end
