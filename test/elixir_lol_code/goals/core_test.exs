defmodule ElixirLolCode.Goals.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Goals.{Core, Goal, Progress, Result}
  alias ElixirLolCode.LaneDetails.LaneGame

  @created ~U[2026-12-10 12:00:00Z]

  defp goal(kind, target, attrs \\ []) do
    struct!(%Goal{puuid: "me", kind: kind, target: target, created_at: @created}, attrs)
  end

  defp lane(game, attrs) do
    minutes =
      for m <- 1..15 do
        %{
          minute: m,
          gold: m * 400,
          cs: m * Keyword.get(attrs, :cs_per_minute, 7),
          xp: m * 300,
          gold_diff: m * 10,
          cs_diff: 0,
          xp_diff: 0
        }
      end

    %LaneGame{
      match_id: game.match_id,
      puuid: game.puuid,
      champion_name: game.champion_name,
      opponent_champion_name: "Zed",
      team_position: game.team_position,
      minutes: minutes,
      deaths:
        Enum.map(
          Keyword.get(attrs, :deaths_at, []),
          &%{at_ms: &1, x: nil, y: nil, killer_champion: nil, participants: 1}
        )
    }
  end

  defp raw_match(puuid, wards) do
    %{
      "info" => %{
        "participants" => [
          %{"puuid" => "other", "visionWardsBoughtInGame" => 9},
          %{"puuid" => puuid, "visionWardsBoughtInGame" => wards}
        ]
      }
    }
  end

  defp eval(goal, game, lane \\ nil, raw \\ nil),
    do: Core.evaluate(goal, Core.facts(game, lane, raw))

  describe "goal kinds" do
    test "CS @10 from the lane phase (timeline)" do
      game = game()
      assert eval(goal(:cs_at_10, 70), game, lane(game, cs_per_minute: 7)) == {:met, 70}
      assert eval(goal(:cs_at_10, 71), game, lane(game, cs_per_minute: 7)) == {:missed, 70}
      assert eval(goal(:cs_at_10, 70), game) == {:unmeasurable, nil}
    end

    test "CS/min from the game, rounded to one decimal before comparing" do
      # 209 CS in 30 Minuten = 6,97 → 7,0
      assert eval(goal(:cs_per_min, 7.0), game(cs: 209)) == {:met, 7.0}
      assert eval(goal(:cs_per_min, 7.5), game(cs: 209)) == {:missed, 7.0}
      assert eval(goal(:cs_per_min, 7.0), game(duration_seconds: 0)) == {:unmeasurable, nil}
    end

    test "deaths at most X" do
      assert eval(goal(:deaths, 4), game(deaths: 4)) == {:met, 4}
      assert eval(goal(:deaths, 4), game(deaths: 5)) == {:missed, 5}
    end

    test "control wards bought from the raw match" do
      game = game(puuid: "me")
      assert eval(goal(:control_wards, 2), game, nil, raw_match("me", 3)) == {:met, 3}
      assert eval(goal(:control_wards, 2), game, nil, raw_match("me", 1)) == {:missed, 1}
      assert eval(goal(:control_wards, 2), game, nil, nil) == {:unmeasurable, nil}
      assert eval(goal(:control_wards, 2), game, nil, %{"info" => %{}}) == {:unmeasurable, nil}
    end

    test "vision score per minute" do
      assert eval(goal(:vision_per_min, 1.0), game(vision_score: 30)) == {:met, 1.0}
      assert eval(goal(:vision_per_min, 1.2), game(vision_score: 30)) == {:missed, 1.0}
    end

    test "gold lead @15 from the stored timeline diff, else from the lane phase" do
      assert eval(goal(:gold_diff_at_15, 0), game(gold_diff_at_15: 350)) == {:met, 350}
      assert eval(goal(:gold_diff_at_15, 0), game(gold_diff_at_15: -20)) == {:missed, -20}
      assert eval(goal(:gold_diff_at_15, 0), game()) == {:unmeasurable, nil}

      game = game()
      assert eval(goal(:gold_diff_at_15, 100), game, lane(game, [])) == {:met, 150}
    end

    test "kill participation in percent" do
      assert eval(goal(:kill_participation, 50), game(kill_participation: 0.55)) == {:met, 55}
      assert eval(goal(:kill_participation, 60), game(kill_participation: 0.55)) == {:missed, 55}

      assert eval(goal(:kill_participation, 50), game(kill_participation: nil)) ==
               {:unmeasurable, nil}
    end

    test "no death before minute X from the timeline" do
      game = game()
      goal = goal(:no_death_before, 10)

      assert eval(goal, game, lane(game, deaths_at: [372_000, 800_000])) == {:missed, 372_000}
      assert eval(goal, game, lane(game, deaths_at: [600_000])) == {:met, 600_000}
      assert eval(goal, game, lane(game, [])) == {:met, :none}
      assert eval(goal, game) == {:unmeasurable, nil}

      short = game(duration_seconds: 500)
      assert eval(goal, short, lane(short, [])) == {:unmeasurable, :none}
    end

    test "every kind has a spec, parses from text and describes itself" do
      for %{kind: kind} <- Core.kinds() do
        assert Core.parse_kind(Atom.to_string(kind)) == kind
        assert is_binary(Core.describe(goal(kind, 5)))
      end

      assert Core.parse_kind("gibts_nicht") == nil
      assert Core.describe(goal(:cs_at_10, 70.0)) == "CS @10 ≥ 70"
      assert Core.describe(goal(:deaths, 4.0)) == "Tode ≤ 4"
      assert Core.describe(goal(:cs_per_min, 6.5)) == "CS/Min ≥ 6,5"
      assert Core.describe(goal(:kill_participation, 50.0)) == "Kill-Beteiligung ≥ 50 %"
      assert Core.describe(goal(:no_death_before, 8.0)) == "Kein Tod vor Min. 8"
    end

    test "sources tell the shell what to load" do
      assert Core.sources([goal(:deaths, 3)]) == MapSet.new([:game])

      assert Core.sources([goal(:cs_at_10, 70), goal(:control_wards, 2)]) ==
               MapSet.new([:lane, :raw_match])
    end
  end

  describe "format_value/2" do
    test "per kind" do
      assert Core.format_value(:cs_per_min, 6.8) == "6,8"
      assert Core.format_value(:kill_participation, 55) == "55 %"
      assert Core.format_value(:gold_diff_at_15, -1250) == "-1.250"
      assert Core.format_value(:no_death_before, 372_000) == "erster Tod 6:12"
      assert Core.format_value(:no_death_before, :none) == "kein Tod vor 15:00"
      assert Core.format_value(:deaths, nil) == "–"
    end
  end

  describe "restriction to champion and role" do
    test "applies?/2" do
      ahri_mid = game(champion_name: "Ahri", team_position: "MIDDLE")
      zed_mid = game(champion_name: "Zed", team_position: "MIDDLE")
      ahri_top = game(champion_name: "Ahri", team_position: "TOP")

      any = goal(:deaths, 4)
      ahri = goal(:deaths, 4, champion_name: "Ahri")
      ahri_in_mid = goal(:deaths, 4, champion_name: "Ahri", role: "MIDDLE")

      assert Enum.all?([ahri_mid, zed_mid, ahri_top], &Core.applies?(any, &1))
      assert Core.applies?(ahri, ahri_top)
      refute Core.applies?(ahri, zed_mid)
      assert Core.applies?(ahri_in_mid, ahri_mid)
      refute Core.applies?(ahri_in_mid, ahri_top)
      refute Core.applies?(any, game(remake: true))
    end

    test "restriction text" do
      assert Core.restriction(goal(:deaths, 4)) == nil

      assert Core.restriction(goal(:deaths, 4, champion_name: "MonkeyKing", role: "JUNGLE"), %{
               "MonkeyKing" => "Wukong"
             }) == "Wukong · Jungle"

      assert Core.restriction(goal(:deaths, 4, role: "UTILITY")) == "Support"
    end
  end

  describe "considered_games/2" do
    setup do
      games =
        for i <- 1..30 do
          game(match_id: "M#{i}", ended_at: DateTime.add(@created, (25 - i) * 3600, :second))
        end

      # neueste zuerst: M1 … M30; M1..M25 liegen ab dem Anlegen, M26..M30 davor
      %{games: games}
    end

    test "only games since creation", %{games: games} do
      considered = Core.considered_games(goal(:deaths, 4), games)
      assert length(considered) == 25
      assert Enum.all?(considered, fn {_game, before?} -> not before? end)
    end

    test "retroactive adds up to 20 earlier games, marked", %{games: games} do
      created = DateTime.add(@created, 20 * 3600, :second)

      considered =
        Core.considered_games(goal(:deaths, 4, created_at: created, retroactive: true), games)

      {after_games, before_games} =
        Enum.split_with(considered, fn {_g, before?} -> not before? end)

      assert length(after_games) == 5
      assert length(before_games) == 20
      assert hd(considered) |> elem(0) |> Map.get(:match_id) == "M1"
    end

    test "restricted goals skip other champions", %{games: games} do
      games = [game(champion_name: "Zed", ended_at: DateTime.add(@created, 60)) | games]
      assert length(Core.considered_games(goal(:deaths, 4, champion_name: "Ahri"), games)) == 25
    end
  end

  describe "progress/2" do
    defp results(statuses) do
      statuses
      |> Enum.with_index()
      |> Enum.map(fn {status, i} -> %Result{match_id: "M#{i}", status: status, value: 1} end)
    end

    test "rates, streaks, strip (newest first input)" do
      # neueste zuerst: met, met, unmeasurable, met, missed, met, met, met, missed
      statuses = [:met, :met, :unmeasurable, :met, :missed, :met, :met, :met, :missed]
      progress = Core.progress(goal(:deaths, 4), results(statuses))

      assert %Progress{current_streak: 3, best_streak: 3} = progress
      assert progress.rate_10 == %{met: 6, measured: 8, rate: 75.0}
      assert length(progress.strip) == 9
      assert List.last(progress.strip).match_id == "M0"
      assert progress.trend == nil
      assert progress.baseline == nil
    end

    test "best streak can lie in the past" do
      statuses = [:missed, :met, :missed] ++ List.duplicate(:met, 5) ++ [:missed]
      progress = Core.progress(goal(:deaths, 4), results(statuses))
      assert progress.current_streak == 0
      assert progress.best_streak == 5
    end

    test "no games → empty progress" do
      progress = Core.progress(goal(:deaths, 4), [])
      assert progress.rate_10 == %{met: 0, measured: 0, rate: nil}
      assert progress.strip == []
      assert progress.history == []
    end

    test "trend compares the last 10 with the 10 before" do
      up =
        Core.progress(
          goal(:deaths, 4),
          results(List.duplicate(:met, 10) ++ List.duplicate(:missed, 10))
        )

      assert up.trend == :up
      assert up.rate_20.rate == 50.0
      assert length(up.history) == 16
      assert List.first(up.history) == 0.0
      assert List.last(up.history) == 100.0

      down =
        Core.progress(
          goal(:deaths, 4),
          results(List.duplicate(:missed, 10) ++ List.duplicate(:met, 6))
        )

      assert down.trend == :down

      flat = Core.progress(goal(:deaths, 4), results(List.duplicate(:met, 20)))
      assert flat.trend == :flat
    end

    test "baseline from retroactive games" do
      results =
        results([:met, :missed, :met, :missed])
        |> Enum.with_index()
        |> Enum.map(fn {r, i} -> %{r | before_goal?: i >= 2} end)

      progress = Core.progress(goal(:deaths, 4, retroactive: true), results)
      assert progress.baseline == %{met: 1, measured: 2, rate: 50.0}
    end

    test "results/3 evaluates considered games with their facts" do
      game = game(match_id: "A", deaths: 2)
      other = game(match_id: "B", deaths: 7)
      facts = %{"A" => Core.facts(game, nil, nil)}

      assert [
               %Result{match_id: "A", status: :met},
               %Result{match_id: "B", status: :missed, before_goal?: true}
             ] =
               Core.results(goal(:deaths, 4), [{game, false}, {other, true}], facts)
    end
  end

  describe "new_goal/3 and changes/2" do
    @now ~U[2026-12-19 18:00:00Z]

    test "valid goal with restriction" do
      params = %{
        "kind" => "cs_per_min",
        "target" => "6,56",
        "champion_name" => "Ahri",
        "role" => "MIDDLE",
        "retroactive" => "true"
      }

      assert {:ok,
              %Goal{
                puuid: "me",
                kind: :cs_per_min,
                target: 6.6,
                champion_name: "Ahri",
                role: "MIDDLE",
                retroactive: true,
                created_at: @now
              }} = Core.new_goal(params, "me", @now)
    end

    test "blank restriction → nil, integers are rounded" do
      assert {:ok, %Goal{target: 70.0, champion_name: nil, role: nil, retroactive: false}} =
               Core.new_goal(
                 %{"kind" => "cs_at_10", "target" => "69.6", "champion_name" => "", "role" => ""},
                 "me",
                 @now
               )
    end

    test "errors in German" do
      assert {:error, %{kind: "Bitte einen Zieltyp wählen."}} = Core.new_goal(%{}, "me", @now)

      assert {:error, %{target: "Bitte eine Zahl eingeben."}} =
               Core.new_goal(%{"kind" => "deaths", "target" => "viele"}, "me", @now)

      assert {:error, %{target: "Erlaubt: 1 bis 15."}} =
               Core.new_goal(%{"kind" => "no_death_before", "target" => "20"}, "me", @now)

      assert {:error, %{role: "Unbekannte Rolle."}} =
               Core.new_goal(%{"kind" => "deaths", "target" => "3", "role" => "ADC"}, "me", @now)
    end

    test "changes keep the kind" do
      assert {:ok, %{target: 5.0, role: "TOP", champion_name: nil, retroactive: false}} =
               Core.changes(goal(:deaths, 4), %{
                 "kind" => "cs_at_10",
                 "target" => "5",
                 "role" => "TOP"
               })
    end

    test "format_target/1 for the edit form" do
      assert Core.format_target(goal(:cs_per_min, 6.5)) == "6,5"
      assert Core.format_target(goal(:deaths, 4.0)) == "4"
    end
  end
end
