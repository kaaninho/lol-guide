defmodule ElixirLolCode.Insights.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Insights.{Core, Report, Row}

  @all_functions [
    :champion_pool,
    :matchups,
    :synergies,
    :duo_partners,
    :game_length,
    :hours,
    :weekdays,
    :tilt,
    :sessions,
    :lane_phase,
    :objectives,
    :trend
  ]

  defp keys(rows), do: Enum.map(rows, & &1.key)
  defp row(rows, key), do: Enum.find(rows, &(&1.key == key))
  defp at(hh_mm), do: DateTime.new!(~D[2026-01-05], Time.from_iso8601!(hh_mm <> ":00"))

  describe "wilson_lower_bound/3" do
    test "0 games is 0.0" do
      assert Core.wilson_lower_bound(0, 0) == 0.0
    end

    test "known values" do
      assert_in_delta Core.wilson_lower_bound(5, 10), 0.23659, 0.00001
      assert_in_delta Core.wilson_lower_bound(10, 10), 0.72246, 0.00001
      assert Core.wilson_lower_bound(0, 10) == 0.0
    end

    test "z = 0 is the plain win rate" do
      assert_in_delta Core.wilson_lower_bound(5, 10, 0.0), 0.5, 1.0e-12
    end

    test "stays within 0..1 and below the win rate" do
      for games <- 1..30, wins <- 0..games do
        lb = Core.wilson_lower_bound(wins, games)
        assert lb >= 0.0 and lb <= 1.0
        assert lb <= wins / games
      end
    end
  end

  describe "empty input" do
    test "every function returns []" do
      for fun <- @all_functions do
        assert apply(Core, fun, [[]]) == [], "#{fun} should return []"
        assert apply(Core, fun, [[game(remake: true)]]) == [], "#{fun} should ignore remakes"
      end

      assert Core.pick_suggestions([], "Zed") == []
    end

    test "report with zeros" do
      assert Core.report([]) == %Report{}
      assert %Report{games: 0, wins: 0, losses: 0} = Core.report([game(remake: true)])
    end
  end

  describe "champion_pool/2" do
    setup do
      games = [
        game(
          win: true,
          kills: 5,
          deaths: 2,
          assists: 5,
          cs: 200,
          duration_seconds: 1800,
          kill_participation: 0.5,
          damage_share: 0.25,
          vision_score: 30
        ),
        game(
          win: false,
          kills: 1,
          deaths: 4,
          assists: 3,
          cs: 160,
          duration_seconds: 1200,
          kill_participation: 0.4,
          damage_share: 0.2,
          vision_score: 20
        ),
        game(
          win: true,
          kills: 8,
          deaths: 0,
          assists: 6,
          cs: 240,
          duration_seconds: 1800,
          kill_participation: 0.6,
          damage_share: 0.3,
          vision_score: 46
        ),
        game(champion_name: "Zed", win: true),
        game(champion_name: "Yasuo", remake: true)
      ]

      %{games: games}
    end

    test "aggregates per champion with exact metrics", %{games: games} do
      [ahri, zed] = Core.champion_pool(games)

      assert %Row{
               key: "Ahri",
               label: "Ahri",
               games: 3,
               wins: 2,
               losses: 1,
               win_rate: 66.7,
               confidence: 20.8,
               low_sample: false
             } = ahri

      assert ahri.metrics == %{
               kda: 4.67,
               avg_kills: 4.7,
               avg_deaths: 2.0,
               avg_assists: 4.7,
               cs_per_min: 7.5,
               kill_participation: 50.0,
               damage_share: 25.0,
               vision_per_min: 1.2
             }

      assert %Row{key: "Zed", games: 1, wins: 1, win_rate: 100.0, confidence: 20.7} = zed
      assert zed.low_sample
    end

    test "min_games option", %{games: games} do
      rows = Core.champion_pool(games, min_games: 4)
      assert Enum.all?(rows, & &1.low_sample)
      rows = Core.champion_pool(games, min_games: 1)
      refute Enum.any?(rows, & &1.low_sample)
    end

    test "tolerates nil fields" do
      [row] =
        Core.champion_pool([
          game(
            kills: nil,
            deaths: nil,
            assists: nil,
            cs: nil,
            duration_seconds: nil,
            kill_participation: nil,
            damage_share: nil,
            vision_score: nil,
            win: nil
          )
        ])

      assert row.games == 1 and row.wins == 0 and row.losses == 1

      assert row.metrics == %{
               kda: 0.0,
               avg_kills: nil,
               avg_deaths: nil,
               avg_assists: nil,
               cs_per_min: nil,
               kill_participation: nil,
               damage_share: nil,
               vision_per_min: nil
             }
    end

    test "sorts by confidence, then games, then key" do
      games =
        [game(champion_name: "Zed"), game(champion_name: "Annie")] ++
          List.duplicate(game(champion_name: "Lux", win: false), 2) ++
          [game(champion_name: "Sona", win: false)]

      assert keys(Core.champion_pool(games)) == ["Annie", "Zed", "Lux", "Sona"]
    end
  end

  describe "matchups/2" do
    test "groups by own and opponent champion, only games with opponent" do
      games = [
        game(
          opponent_champion_name: "Zed",
          win: true,
          kills: 4,
          deaths: 1,
          assists: 2,
          gold_diff_at_15: 500,
          cs_diff_at_15: 10
        ),
        game(opponent_champion_name: "Zed", win: false, kills: 0, deaths: 3, assists: 1),
        game(opponent_champion_name: "Syndra", win: true),
        game(opponent_champion_name: nil),
        game(opponent_champion_name: "Zed", remake: true, gold_diff_at_15: -9999)
      ]

      [syndra, zed] = Core.matchups(games)

      assert %Row{key: {"Ahri", "Zed"}, label: "Ahri vs. Zed", games: 2, wins: 1} = zed
      assert zed.metrics == %{kda: 1.75, avg_gold_diff_at_15: 500.0, avg_cs_diff_at_15: 10.0}

      assert %Row{key: {"Ahri", "Syndra"}, label: "Ahri vs. Syndra", games: 1} = syndra
      assert syndra.metrics == %{kda: 5.0, avg_gold_diff_at_15: nil, avg_cs_diff_at_15: nil}
    end
  end

  describe "pick_suggestions/3" do
    setup do
      games = [
        game(opponent_champion_name: "Zed", win: true, gold_diff_at_15: 300),
        game(opponent_champion_name: "Zed", win: true, gold_diff_at_15: 100),
        game(opponent_champion_name: "Syndra", win: false),
        game(opponent_champion_name: "Syndra", win: false),
        game(champion_name: "Yasuo", opponent_champion_name: "Zed", win: false),
        game(
          champion_name: "Annie",
          team_position: "TOP",
          opponent_champion_name: "Zed",
          win: true
        ),
        game(champion_name: "Lux", opponent_champion_name: "Syndra")
      ]

      %{games: games}
    end

    test "only own champions with games against that enemy", %{games: games} do
      [ahri, annie, yasuo] = Core.pick_suggestions(games, "Zed")

      assert %Row{key: "Ahri", games: 2, wins: 2, win_rate: 100.0, confidence: 34.2} = ahri
      assert ahri.metrics == %{avg_gold_diff_at_15: 200.0, overall_win_rate: 50.0}
      assert %Row{key: "Annie", confidence: 20.7} = annie
      assert annie.metrics == %{avg_gold_diff_at_15: nil, overall_win_rate: 100.0}
      assert %Row{key: "Yasuo", games: 1, wins: 0, confidence: +0.0} = yasuo
    end

    test "team_position filter", %{games: games} do
      assert keys(Core.pick_suggestions(games, "Zed", team_position: "MIDDLE")) ==
               ["Ahri", "Yasuo"]

      assert keys(Core.pick_suggestions(games, "Zed", team_position: "TOP")) == ["Annie"]
    end

    test "unknown enemy", %{games: games} do
      assert Core.pick_suggestions(games, "Teemo") == []
    end
  end

  describe "synergies/2" do
    test "win rate per allied champion" do
      games = [
        game(win: true, allies: [mate("Leona"), mate("Jinx")]),
        game(win: false, allies: [mate("Leona")]),
        game(win: true, allies: [mate("Thresh")]),
        game(win: true),
        game(remake: true, allies: [mate("Leona")])
      ]

      rows = Core.synergies(games)
      assert keys(rows) == ["Jinx", "Thresh", "Leona"]

      assert %Row{label: "Leona", games: 2, wins: 1, confidence: 9.5, metrics: %{}} =
               row(rows, "Leona")
    end
  end

  describe "duo_partners/2" do
    test "allies with at least 2 shared games, sorted by games" do
      t = ~U[2026-01-05 18:00:00Z]

      games = [
        # bewusst nicht chronologisch: der jüngste Name soll gewinnen
        game(
          started_at: DateTime.add(t, 2, :day),
          allies: [mate("Leona", puuid: "p1", game_name: "NewName"), mate("Jinx", puuid: "p2")]
        ),
        game(started_at: t, allies: [mate("Leona", puuid: "p1", game_name: "OldName")]),
        game(
          started_at: DateTime.add(t, 1, :day),
          win: false,
          allies: [mate("Lux", puuid: "p1", game_name: nil), mate("Jinx", puuid: "p2")]
        ),
        game(allies: [mate("Thresh", puuid: "p3", game_name: "Solo")]),
        game(remake: true, allies: [mate("Thresh", puuid: "p3")])
      ]

      assert [p1, p2] = Core.duo_partners(games)
      assert %Row{key: "p1", label: "NewName", games: 3, wins: 2, losses: 1} = p1
      assert %Row{key: "p2", label: "Unbekannt", games: 2, wins: 1} = p2
    end
  end

  describe "game_length/2" do
    test "buckets with inclusive mid range" do
      games = [
        game(duration_seconds: 1499, win: true),
        game(duration_seconds: 1500, win: false),
        game(duration_seconds: 2100, win: true),
        game(duration_seconds: 2101, win: false),
        game(duration_seconds: nil)
      ]

      assert [early, mid, late] = Core.game_length(games)

      assert %Row{key: :early, label: "Unter 25 Min.", games: 1, metrics: %{avg_minutes: 25.0}} =
               early

      assert %Row{key: :mid, label: "25–35 Min.", games: 2, wins: 1} = mid
      assert mid.metrics == %{avg_minutes: 30.0}
      assert %Row{key: :late, label: "Über 35 Min.", games: 1, wins: 0} = late
    end

    test "only buckets with games" do
      assert keys(Core.game_length([game(duration_seconds: 3000)])) == [:late]
    end
  end

  describe "hours/2 and weekdays/2" do
    setup do
      games = [
        game(started_at: ~U[2026-01-04 23:30:00Z], win: true),
        game(started_at: ~U[2026-01-04 22:10:00Z], win: false),
        game(started_at: ~U[2026-01-05 20:15:00Z], win: true),
        game(started_at: nil)
      ]

      %{games: games}
    end

    test "UTC", %{games: games} do
      hours = Core.hours(games)
      assert keys(hours) == [20, 22, 23]
      assert %Row{label: "20 Uhr", games: 1, wins: 1} = row(hours, 20)

      assert [%Row{key: 1, label: "Montag", games: 1}, %Row{key: 7, label: "Sonntag", games: 2}] =
               Core.weekdays(games)
    end

    test "positive offset crosses midnight", %{games: games} do
      hours = Core.hours(games, utc_offset_minutes: 60)
      assert keys(hours) == [0, 21, 23]
      assert %Row{label: "0 Uhr", games: 1, wins: 1} = row(hours, 0)

      assert [%Row{key: 1, games: 2, wins: 2}, %Row{key: 7, games: 1, wins: 0}] =
               Core.weekdays(games, utc_offset_minutes: 60)
    end

    test "negative offset crosses midnight backwards" do
      games = [game(started_at: ~U[2026-01-05 00:30:00Z])]
      assert [%Row{key: 22, label: "22 Uhr"}] = Core.hours(games, utc_offset_minutes: -120)
      assert [%Row{key: 7, label: "Sonntag"}] = Core.weekdays(games, utc_offset_minutes: -120)
    end

    test "all weekday labels" do
      games =
        for d <- 5..11, do: game(started_at: DateTime.new!(Date.new!(2026, 1, d), ~T[12:00:00]))

      assert Enum.map(Core.weekdays(games), & &1.label) ==
               ~w(Montag Dienstag Mittwoch Donnerstag Freitag Samstag Sonntag)
    end
  end

  describe "tilt/2 and sessions/2" do
    # Session A (je 30 Min.): L L L L W W, Session B: L W
    setup do
      games = [
        game(match_id: "g1", started_at: at("18:00"), win: false),
        game(match_id: "g2", started_at: at("18:40"), win: false),
        game(match_id: "g3", started_at: at("19:20"), win: false),
        game(match_id: "g4", started_at: at("19:55"), win: false),
        game(match_id: "g5", started_at: at("20:30"), win: true),
        game(match_id: "g6", started_at: at("21:05"), win: true),
        game(match_id: "g7", started_at: at("23:00"), win: false),
        # Lücke genau 30 Min. → selbe Session
        game(match_id: "g8", started_at: ~U[2026-01-06 00:00:00Z], win: true),
        game(match_id: "remake", started_at: at("23:31"), remake: true, win: false),
        game(match_id: "no-start", started_at: nil, win: false)
      ]

      %{games: Enum.shuffle(games)}
    end

    test "tilt counts losses directly before, within the session", %{games: games} do
      rows = Core.tilt(games)

      assert Enum.map(rows, &{&1.key, &1.label, &1.games, &1.wins}) == [
               {0, "Nach 0 Niederlagen", 3, 1},
               {1, "Nach 1 Niederlagen", 2, 1},
               {2, "Nach 2 Niederlagen", 1, 0},
               {3, "Nach 3+ Niederlagen", 2, 1}
             ]
    end

    test "sessions by position in session", %{games: games} do
      rows = Core.sessions(games)

      assert Enum.map(rows, &{&1.key, &1.label, &1.games, &1.wins}) == [
               {1, "Spiel 1", 2, 0},
               {2, "Spiel 2", 2, 1},
               {3, "Spiel 3", 1, 0},
               {4, "Spiel 4", 1, 0},
               {5, "Spiel 5+", 2, 2}
             ]

      assert Enum.all?(rows, &(&1.metrics == %{sessions: 2}))
    end

    test "session_gap_minutes option", %{games: games} do
      assert [%Row{metrics: %{sessions: 1}} | _] = Core.sessions(games, session_gap_minutes: 120)
      # 10-Min.-Lücken trennen bei Gap 5: [g1] [g2] [g3..g6] [g7] [g8]
      assert [%Row{metrics: %{sessions: 5}} | _] = Core.sessions(games, session_gap_minutes: 5)
    end

    test "gap of 31 minutes starts a new session, missing ended_at uses duration" do
      games = [
        game(started_at: at("18:00"), ended_at: nil, duration_seconds: 1800, win: false),
        game(started_at: at("19:01"), win: false)
      ]

      assert [%Row{key: 0, games: 2}] = Core.tilt(games)
      assert [%Row{key: 1, games: 2, metrics: %{sessions: 2}}] = Core.sessions(games)
    end
  end

  describe "lane_phase/2" do
    test "averages over games with timeline data" do
      games = [
        game(
          win: true,
          gold_diff_at_10: 200,
          gold_diff_at_15: 400,
          cs_diff_at_10: 5,
          cs_diff_at_15: 8,
          xp_diff_at_10: 100,
          xp_diff_at_15: 300,
          deaths_before_15: 0
        ),
        game(
          win: false,
          gold_diff_at_10: -100,
          gold_diff_at_15: -300,
          cs_diff_at_10: -3,
          cs_diff_at_15: -6,
          xp_diff_at_10: -50,
          xp_diff_at_15: -200,
          deaths_before_15: 2
        ),
        game(win: true, gold_diff_at_15: 0, deaths_before_15: 1),
        game(win: false),
        game(champion_name: "Zed", win: true),
        game(champion_name: "Lux", win: true, gold_diff_at_15: 50)
      ]

      [ahri, lux] = Core.lane_phase(games)

      assert %Row{key: "Ahri", games: 3, wins: 2} = ahri

      assert ahri.metrics == %{
               avg_gold_diff_at_10: 50.0,
               avg_gold_diff_at_15: 33.3,
               avg_cs_diff_at_10: 1.0,
               avg_cs_diff_at_15: 1.0,
               avg_xp_diff_at_15: 50.0,
               avg_deaths_before_15: 1.0,
               lane_lead_rate: 33.3,
               win_rate_when_ahead: 100.0,
               win_rate_when_behind: 0.0
             }

      assert %Row{key: "Lux", games: 1} = lux
      assert lux.metrics.win_rate_when_ahead == 100.0
      assert lux.metrics.win_rate_when_behind == nil
      assert lux.metrics.avg_gold_diff_at_10 == nil
      assert lux.metrics.lane_lead_rate == 100.0
    end
  end

  describe "objectives/2" do
    test ":all first, then per champion" do
      games = [
        game(
          dragon_takedowns: 2,
          baron_takedowns: 1,
          herald_takedowns: 0,
          turret_takedowns: 3,
          first_blood: true,
          kill_participation: 0.5
        ),
        game(
          dragon_takedowns: 1,
          baron_takedowns: 0,
          herald_takedowns: 1,
          turret_takedowns: 2,
          kill_participation: 0.7
        ),
        game(champion_name: "Zed", first_blood: true, kill_participation: nil, win: false)
      ]

      assert [all, ahri, zed] = Core.objectives(games)

      assert %Row{key: :all, label: "Alle Spiele", games: 3, wins: 2} = all

      assert all.metrics == %{
               avg_dragons: 1.0,
               avg_barons: 0.3,
               avg_heralds: 0.3,
               avg_turrets: 1.7,
               first_blood_rate: 66.7,
               vision_per_min: 1.0,
               kill_participation: 60.0
             }

      assert %Row{key: "Ahri", games: 2} = ahri

      assert ahri.metrics == %{
               avg_dragons: 1.5,
               avg_barons: 0.5,
               avg_heralds: 0.5,
               avg_turrets: 2.5,
               first_blood_rate: 50.0,
               vision_per_min: 1.0,
               kill_participation: 60.0
             }

      assert %Row{key: "Zed"} = zed
      assert zed.metrics.kill_participation == nil
      assert zed.metrics.first_blood_rate == 100.0
    end
  end

  describe "trend/2" do
    test "sorts patches numerically" do
      games = [
        game(patch: "16.10", kills: 10, deaths: 0, assists: 0),
        game(patch: "16.9"),
        game(patch: "16.2", win: false),
        game(patch: "15.24"),
        game(patch: "16.10", kills: 0, deaths: 4, assists: 2, win: false),
        game(patch: nil)
      ]

      rows = Core.trend(games)
      assert keys(rows) == ["15.24", "16.2", "16.9", "16.10"]

      assert %Row{label: "Patch 16.10", games: 2, wins: 1, metrics: %{kda: 3.0}} =
               row(rows, "16.10")
    end
  end

  describe "report/2" do
    setup do
      games =
        for i <- 0..19 do
          game(
            champion_name: Enum.at(["Ahri", "Zed", "Lux"], rem(i, 3)),
            opponent_champion_name: Enum.at(["Syndra", "Zed", nil, "Yasuo"], rem(i, 4)),
            win: rem(i * 7, 5) < 3,
            remake: i == 13,
            patch: "16.#{rem(i, 4) + 8}",
            started_at: DateTime.add(~U[2026-01-01 10:00:00Z], i * 97, :minute),
            duration_seconds: 1200 + i * 60,
            gold_diff_at_15: if(rem(i, 2) == 0, do: i * 10 - 100),
            allies: [mate("Leona", puuid: "duo", game_name: "Duo"), mate("Jinx#{rem(i, 5)}")]
          )
        end

      %{games: games}
    end

    test "fills every field consistently with the single functions", %{games: games} do
      opts = [min_games: 2, utc_offset_minutes: 60]
      report = Core.report(games, opts)

      played = Enum.reject(games, & &1.remake)
      wins = Enum.count(played, & &1.win)
      assert report.games == 19
      assert report.wins == wins
      assert report.losses == 19 - wins

      for fun <- @all_functions do
        assert Map.fetch!(report, fun) == apply(Core, fun, [games, opts]), "#{fun} differs"
        assert Map.fetch!(report, fun) != [], "#{fun} is empty"
      end
    end

    test "row invariants hold for every row", %{games: games} do
      for min_games <- [1, 3, 5] do
        report = Core.report(games, min_games: min_games)

        for fun <- @all_functions, %Row{} = r <- Map.fetch!(report, fun) do
          assert r.games > 0
          assert r.wins + r.losses == r.games
          assert r.win_rate == Float.round(r.wins / r.games * 100, 1)
          assert r.confidence <= r.win_rate
          assert r.confidence >= 0.0
          assert r.low_sample == r.games < min_games
          assert is_binary(r.label)
          assert is_map(r.metrics)
        end
      end
    end

    test "games are counted once per time based analysis", %{games: games} do
      report = Core.report(games)

      for fun <- [:game_length, :hours, :weekdays, :tilt, :sessions, :trend] do
        assert report |> Map.fetch!(fun) |> Enum.map(& &1.games) |> Enum.sum() == 19,
               "#{fun} must partition the games"
      end

      assert report.champion_pool |> Enum.map(& &1.games) |> Enum.sum() == 19
      assert [%Row{key: :all, games: 19} | _] = report.objectives
      assert [%Row{key: "duo", label: "Duo", games: 19} | jinx] = report.duo_partners

      assert Enum.map(jinx, &{&1.label, &1.games}) ==
               List.duplicate({"Unbekannt", 4}, 4) ++ [{"Unbekannt", 3}]
    end
  end
end
