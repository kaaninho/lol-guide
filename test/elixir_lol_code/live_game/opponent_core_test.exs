defmodule ElixirLolCode.LiveGame.Opponent.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.LiveGame.{OpponentProfile, Participant}
  alias ElixirLolCode.LiveGame.Opponent.Core
  alias ElixirLolCode.Profiles.RankedEntry

  @now ~U[2026-12-14 20:00:00Z]
  @puuid "PUUID-OPP"

  defp participant(attrs \\ []) do
    struct!(
      %Participant{
        puuid: @puuid,
        team_id: 200,
        game_name: "Enemy Mid",
        tag_line: "EUW",
        champion_key: 92,
        champion_id: "Riven",
        champion_name: "Riven",
        rank_status: :ok,
        solo_rank: %RankedEntry{
          queue: :solo_duo,
          tier: "GOLD",
          rank: "I",
          wins: 30,
          losses: 20,
          win_rate: 60.0
        }
      },
      attrs
    )
  end

  # Ein rohes match-v5-Match mit dem Gegner (und einem Mitspieler eines anderen Spielers).
  # `n` = Stunden vor `@now`, zu denen das Spiel endete.
  defp raw(n, attrs \\ []) do
    attrs = Map.new(attrs)
    ended_ms = DateTime.to_unix(DateTime.add(@now, -n * 3600, :second), :millisecond)

    %{
      "metadata" => %{"matchId" => Map.get(attrs, :id, "EUW1_#{n}")},
      "info" => %{
        "queueId" => Map.get(attrs, :queue, 420),
        "gameStartTimestamp" => ended_ms - 1_800_000,
        "gameEndTimestamp" => ended_ms,
        "gameDuration" => 1800,
        "participants" => [
          %{
            "puuid" => @puuid,
            "teamId" => 200,
            "championName" => Map.get(attrs, :champion, "Riven"),
            "teamPosition" => Map.get(attrs, :role, "TOP"),
            "win" => Map.get(attrs, :win, true),
            "kills" => Map.get(attrs, :kills, 5),
            "deaths" => Map.get(attrs, :deaths, 2),
            "assists" => Map.get(attrs, :assists, 3),
            "gameEndedInEarlySurrender" => Map.get(attrs, :remake, false)
          },
          %{
            "puuid" => "PUUID-SOMEONE",
            "teamId" => 100,
            "championName" => "Garen",
            "teamPosition" => "TOP",
            "win" => not Map.get(attrs, :win, true)
          }
        ]
      }
    }
  end

  # `count` Spiele, ältestes zuerst, im Abstand von 30 Stunden (keine „heute“-Häufung).
  defp raws(count, attrs_fun) do
    for i <- 1..count//1, do: raw(30 * i, attrs_fun.(i))
  end

  defp build(raw_matches, opts \\ []) do
    Core.build(Keyword.get(opts, :participant, participant()), %{
      mastery: Keyword.get(opts, :mastery, {:ok, mastery(50_000)}),
      raw_matches: raw_matches,
      missing_games: Keyword.get(opts, :missing, 0),
      now: @now
    })
  end

  defp mastery(points, level \\ 7),
    do: %{"championId" => 92, "championLevel" => level, "championPoints" => points}

  defp keys(%OpponentProfile{labels: labels}), do: Enum.map(labels, & &1.key)

  describe "helpers" do
    test "match id query and ids to fetch" do
      assert Core.recent_games() == 20
      assert %{start: 0, count: 20, queue: 420} = Core.match_ids_page_opts()

      ids = for i <- 1..25, do: "EUW1_#{i}"
      assert Core.ids_to_fetch(ids, %{"EUW1_2" => %{}, "EUW1_22" => %{}}) |> length() == 19
      assert Core.ids_to_fetch(["A", "B", "C"], %{"B" => %{}}) == ["A", "C"]
    end

    test "points and role labels" do
      assert Core.points(950) == "950"
      assert Core.points(31_050) == "31k"
      assert Core.points(312_400) == "312k"
      assert Core.points(1_250_000) == "1,3 Mio."
      assert Core.role_label("UTILITY") == "Support"
      assert Core.role_label("MIDDLE") == "Mid"
      assert Core.role_label(nil) == nil
    end
  end

  describe "build/2 stats" do
    test "mastery, champion games, win rate, KDA, rank and identity" do
      matches = [
        raw(1, win: true, kills: 10, deaths: 2, assists: 4),
        raw(2, win: false, kills: 2, deaths: 6, assists: 2),
        raw(3, champion: "Garen", win: true),
        raw(4, champion: "riven", win: true, kills: 0, deaths: 0, assists: 6)
      ]

      p = build(matches, mastery: {:ok, mastery(312_000, 9)})

      assert %OpponentProfile{
               puuid: @puuid,
               game_name: "Enemy Mid",
               champion_name: "Riven",
               rank_status: :ok,
               solo_rank: %RankedEntry{tier: "GOLD"},
               mastery_status: :ok,
               mastery_level: 9,
               mastery_points: 312_000,
               games: 4,
               champion_games: 3,
               champion_wins: 2,
               champion_win_rate: 66.7,
               avg_kills: 4.0,
               avg_deaths: 2.7,
               avg_assists: 4.0,
               streak: {:win, 1}
             } = p

      # (12 + 12) / 8
      assert p.kda == 3.0
    end

    test "KDA without deaths divides by one; no champion games → nil" do
      assert build([raw(1, kills: 3, deaths: 0, assists: 4)]).kda == 7.0
      p = build([raw(1, champion: "Garen")])
      assert p.kda == nil and p.champion_games == 0 and p.champion_win_rate == 0.0
    end

    test "ignores remakes, other queues, foreign matches and duplicates; keeps the newest 20" do
      foreign = put_in(raw(5), ["info", "participants"], [])

      matches =
        raws(22, fn _ -> [] end) ++
          [raw(1, remake: true, id: "R"), raw(2, queue: 440, id: "F"), foreign, raw(30)]

      p = build(matches, missing: 2)
      assert p.games == 20
      assert p.missing_games == 2
    end

    test "mastery not found counts as zero, other errors mark the mastery" do
      p = build([raw(1)], mastery: {:error, :not_found})
      assert {p.mastery_status, p.mastery_points, p.mastery_level} == {:ok, 0, 0}

      p = build([raw(1)], mastery: {:error, :rate_limited})
      assert p.mastery_status == :error
    end

    test "streak counts consecutive results from the newest game over all champions" do
      matches = [
        raw(1, win: true),
        raw(2, champion: "Garen", win: true),
        raw(3, win: false),
        raw(4, win: true)
      ]

      assert build(matches).streak == {:win, 2}
      assert build([]).streak == nil
    end

    test "main role needs 5 games and a 50 % share; expected role" do
      four = raws(4, fn _ -> [role: "MIDDLE"] end)
      assert build(four).main_role == nil

      five = raws(5, fn i -> [role: if(i <= 3, do: "MIDDLE", else: "TOP")] end)
      assert %{main_role: "MIDDLE", main_role_games: 3, expected_role: "MIDDLE"} = build(five)

      split = raws(6, fn i -> [role: Enum.at(~w(TOP MIDDLE JUNGLE), rem(i, 3))] end)
      assert build(split).main_role == nil

      assert build([raw(1)], participant: participant(smite?: true)).expected_role == "JUNGLE"
      assert build([raw(1, champion: "Garen")]).expected_role == nil
    end
  end

  describe "labels" do
    test "One-Trick from 70 % of at least 5 games" do
      fourteen = raws(20, fn i -> [champion: if(i <= 14, do: "Riven", else: "Garen")] end)
      assert :one_trick in keys(build(fourteen))

      thirteen = raws(20, fn i -> [champion: if(i <= 13, do: "Riven", else: "Garen")] end)
      refute :one_trick in keys(build(thirteen))

      refute :one_trick in keys(build(raws(4, fn _ -> [] end)))
      assert :one_trick in keys(build(raws(5, fn _ -> [] end)))
    end

    test "first time: low mastery and no game on the champion" do
      garen = raws(3, fn _ -> [champion: "Garen"] end)

      assert :first_time in keys(build(garen, mastery: {:ok, mastery(9_999)}))
      assert :first_time in keys(build(garen, mastery: {:error, :not_found}))
      refute :first_time in keys(build(garen, mastery: {:ok, mastery(10_000)}))
      refute :first_time in keys(build(garen, mastery: {:error, :rate_limited}))
      refute :first_time in keys(build([raw(1)], mastery: {:ok, mastery(500)}))
      refute :first_time in keys(build([], mastery: {:ok, mastery(500)}))
    end

    test "win streak from 5, loss streak from 4, with the length in the text" do
      wins = fn n -> raws(n, fn _ -> [win: true] end) end
      losses = fn n -> raws(n, fn _ -> [win: false] end) end

      refute :win_streak in keys(build(wins.(4)))
      assert [%{text: "Siegesserie 5", tone: :warning}] = streak_labels(build(wins.(5)))
      assert [%{text: "Siegesserie 7"}] = streak_labels(build(wins.(7)))

      refute :loss_streak in keys(build(losses.(3)))
      assert [%{text: "Niederlagenserie 4", tone: :chance}] = streak_labels(build(losses.(4)))
    end

    test "Auto-Fill? when the main role does not fit this game" do
      mid = fn champion -> raws(6, fn _ -> [role: "MIDDLE", champion: champion] end) end

      # Riven auf Mid gespielt → passt
      refute :autofill in keys(build(mid.("Riven")))

      # Hauptrolle Mid, Riven nur auf Top gespielt
      off_role = raws(6, fn i -> if i <= 5, do: [role: "MIDDLE", champion: "Garen"], else: [] end)
      assert :autofill in keys(build(off_role))

      # mit Zerschmettern, aber kein Jungler
      assert :autofill in keys(build(mid.("Garen"), participant: participant(smite?: true)))

      # Jungler ohne Zerschmettern
      jungle = raws(6, fn _ -> [role: "JUNGLE", champion: "Garen"] end)
      assert :autofill in keys(build(jungle))
      refute :autofill in keys(build(jungle, participant: participant(smite?: true)))

      # Champion nie gespielt, Rolle unbekannt → keine Aussage
      refute :autofill in keys(build(mid.("Garen")))

      # zu wenig Spiele für eine Hauptrolle
      refute :autofill in keys(build(raws(4, fn _ -> [role: "JUNGLE"] end)))
    end

    test "many games today from 6 games ending within 24 hours" do
      today = fn n -> for i <- 1..n, do: raw(i * 3) end

      assert :many_games_today in keys(build(today.(6)))
      assert build(today.(6)).games_last_24h == 6
      refute :many_games_today in keys(build(today.(5)))

      # Spiel genau 24 h vor `now` zählt noch, 25 h nicht mehr
      assert build([raw(24)]).games_last_24h == 1
      assert build([raw(25)]).games_last_24h == 0
    end
  end

  describe "summary" do
    test "one-trick with high mastery" do
      matches = raws(20, fn i -> [champion: if(i <= 14, do: "Riven", else: "Garen")] end)

      assert build(matches, mastery: {:ok, mastery(312_000)}).summary ==
               "Spielt Riven seit langem (312k Punkte, 14 der letzten 20 Spiele) – nicht unterschätzen."

      assert build(matches).summary ==
               "Spielt fast nur Riven (14 der letzten 20 Spiele) – nicht unterschätzen."
    end

    test "first time, autofill, streaks, experience, default and no data" do
      garen = raws(3, fn _ -> [champion: "Garen"] end)

      assert build(garen, mastery: {:ok, mastery(1_200)}).summary ==
               "Spielt Riven wohl zum ersten Mal (1k Punkte, keines der letzten 3 Spiele) – früh Druck machen."

      off_role = raws(6, fn i -> if i <= 5, do: [role: "MIDDLE", champion: "Garen"], else: [] end)
      assert build(off_role).summary =~ "nicht die Hauptrolle (sonst Mid)"

      losses = raws(4, fn i -> [win: false, champion: if(i == 1, do: "Riven", else: "Garen")] end)
      assert build(losses).summary == "Hat die letzten 4 Spiele verloren – womöglich auf Tilt."

      wins = raws(5, fn i -> [champion: if(i <= 2, do: "Riven", else: "Garen")] end)
      assert build(wins).summary == "5 Siege in Folge – ist gerade in Form."

      assert build([raw(1, champion: "Garen")], mastery: {:ok, mastery(150_000)}).summary ==
               "Erfahren auf Riven (150k Punkte), 0 der letzten 1 Spiele darauf."

      assert build([raw(1), raw(2, win: false)]).summary ==
               "2 der letzten 2 Spiele auf Riven, Winrate 50,0 %."

      assert build([raw(1, champion: "Garen")]).summary ==
               "Hat Riven in den letzten 1 Solo/Duo-Spielen nicht gespielt."

      assert build([]).summary ==
               "Keine aktuellen Solo/Duo-Spiele – zu wenig Daten für eine Einordnung."
    end
  end

  defp streak_labels(profile),
    do: Enum.filter(profile.labels, &(&1.key in [:win_streak, :loss_streak]))
end
