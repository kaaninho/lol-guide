defmodule ElixirLolCode.PostGame.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.LaneDetails.LaneGame
  alias ElixirLolCode.Meta.{BuildRow, BuildsView, ChampionView, MatchupView, Source}
  alias ElixirLolCode.PostGame.{Basis, Comparison, Core, Hint, Review}

  @ended ~U[2026-12-18 21:00:00Z]
  @names %{"Ahri" => "Ahri", "Zed" => "Zed", "Lux" => "Lux"}

  defp source(games, opts \\ []) do
    %Source{
      patches: Keyword.get(opts, :patches, ["16.24"]),
      tiers: ["SILVER", "GOLD"],
      games: games,
      min_games: 30,
      low_sample?: Keyword.get(opts, :low_sample?, false)
    }
  end

  defp meta_matchup(opts \\ []) do
    timeline = Keyword.get(opts, :timeline_games, 200)

    %MatchupView{
      champion: "Ahri",
      role: "MIDDLE",
      opponent: "Zed",
      source: source(230),
      games: 230,
      wins: 120,
      win_rate: 52.2,
      gold: %{at_10: 150.0, at_15: 300.0},
      cs: %{at_10: 4.0, at_15: 6.0},
      xp: %{at_10: 100.0, at_15: 200.0},
      timeline_games: %{at_10: timeline, at_15: timeline}
    }
  end

  defp meta_champion(opts \\ []) do
    %ChampionView{
      champion: "Ahri",
      role: "MIDDLE",
      source: source(500, low_sample?: Keyword.get(opts, :low_sample?, false)),
      games: 500,
      kda: Keyword.get(opts, :kda, 3.0)
    }
  end

  # Das ausgewertete Spiel: Ahri gegen Zed, mit Timeline-Diffs.
  defp the_game(attrs \\ []) do
    game(
      Keyword.merge(
        [
          match_id: "EUW1_THE",
          ended_at: @ended,
          opponent_champion_name: "Zed",
          kills: 4,
          deaths: 2,
          assists: 6,
          gold_diff_at_10: 160,
          gold_diff_at_15: 320,
          cs_diff_at_10: 4,
          cs_diff_at_15: 6,
          xp_diff_at_10: 100,
          xp_diff_at_15: 200,
          deaths_before_15: 1
        ],
        attrs
      )
    )
  end

  # Frühere eigene Spiele (älter als `@ended`).
  defp history(n, attrs) do
    for i <- 1..n do
      game(Keyword.merge([ended_at: DateTime.add(@ended, -i * 3600, :second)], attrs))
    end
  end

  defp row(review, key), do: Enum.find(review.comparisons, &(&1.key == key))

  defp review(game, inputs), do: Core.review(game, Map.put_new(inputs, :names, @names))

  describe "review/2 head" do
    test "champion, opponent, result, K/D/A, date and version" do
      review = review(the_game(patch: "16.24"), %{})

      assert %Review{
               match_id: "EUW1_THE",
               champion: "Ahri",
               opponent: "Zed",
               opponent_name: "Zed",
               role: "MIDDLE",
               win: true,
               kills: 4,
               deaths: 2,
               assists: 6,
               ended_at: @ended,
               version: "16.24.1",
               status: :ok
             } = review
    end
  end

  describe "matchup comparison (meta)" do
    test "compares lane diffs with the meta matchup and names the source" do
      game = the_game(cs_diff_at_10: -8, gold_diff_at_15: 800)
      review = review(game, %{meta_matchup: meta_matchup()})

      cs = row(review, :cs_diff_10)
      assert %Comparison{value: -8, reference: 4.0, delta: -12.0, verdict: :bad} = cs
      assert %Basis{kind: :meta_matchup, games: 200} = cs.basis
      assert cs.basis.text == "Meta Silber/Gold · Patch 16.24 · 200 Spiele"

      assert %Comparison{verdict: :good, delta: 500.0} = row(review, :gold_diff_15)
      assert %Comparison{verdict: :neutral} = row(review, :gold_diff_10)

      assert [
               %Hint{kind: :improve, key: :cs_diff_10} = improve,
               %Hint{kind: :strength} = strength
             ] =
               review.hints

      assert improve.text ==
               "CS-Vorsprung bei 10 Min.: -8 – 12 unter dem Meta-Schnitt in diesem Matchup " <>
                 "(Ahri gegen Zed) (+4)."

      assert strength.text =~ "Goldvorsprung bei 15 Min.: +800 – stärker als der Meta-Schnitt"
      assert strength.text =~ "(+300)"
      refute review.thin?
    end
  end

  describe "fallback cascade" do
    test "meta matchup with too few timeline games → own games against the same opponent" do
      past = history(3, opponent_champion_name: "Zed", cs_diff_at_10: 10)
      others = history(5, opponent_champion_name: "Lux", cs_diff_at_10: -10)

      review =
        review(the_game(), %{
          meta_matchup: meta_matchup(timeline_games: 10),
          history: past ++ others
        })

      cs = row(review, :cs_diff_10)
      assert cs.basis.kind == :own_matchup
      assert cs.basis.text == "deine letzten 3 Spiele mit Ahri gegen Zed"
      assert cs.reference == 10.0
    end

    test "too few games against the opponent → all own games with the champion" do
      past =
        history(2, opponent_champion_name: "Zed", cs_diff_at_10: 10) ++
          history(4, opponent_champion_name: "Lux", cs_diff_at_10: 4)

      review = review(the_game(), %{history: past})

      cs = row(review, :cs_diff_10)
      assert cs.basis.kind == :own_champion
      assert cs.basis.text == "deine letzten 6 Spiele mit Ahri"
      assert_in_delta cs.reference, 6.0, 0.001
    end

    test "KDA from the meta champion (against all), else own games" do
      review = review(the_game(), %{meta_champion: meta_champion(kda: 3.0)})
      assert %Comparison{reference: 3.0, basis: %Basis{kind: :meta_champion}} = row(review, :kda)

      low = review(the_game(), %{meta_champion: meta_champion(low_sample?: true)})
      assert row(low, :kda) == nil

      own = review(the_game(), %{history: history(5, kills: 2, deaths: 4, assists: 2)})
      assert %Comparison{reference: 1.0, basis: %Basis{kind: :own_champion}} = row(own, :kda)
    end

    test "only older games of the same champion and role count, no remakes" do
      newer = game(ended_at: DateTime.add(@ended, 3600, :second), cs_diff_at_10: 50)
      other_champ = history(5, champion_name: "Lux", cs_diff_at_10: 50)
      other_role = history(5, team_position: "TOP", cs_diff_at_10: 50)
      remakes = history(5, remake: true, cs_diff_at_10: 50)
      valid = history(5, cs_diff_at_10: 2)

      review =
        review(the_game(), %{
          history: [newer, the_game() | other_champ ++ other_role ++ remakes ++ valid]
        })

      assert %Comparison{reference: 2.0, basis: %Basis{games: 5}} = row(review, :cs_diff_10)
    end
  end

  describe "thin data, remakes, no timeline" do
    test "without comparison data: no rows, no hints, thin" do
      review = review(the_game(), %{history: history(2, cs_diff_at_10: 0)})

      assert review.comparisons == []
      assert review.hints == []
      assert review.thin?
    end

    test "remakes are not reviewed" do
      review = review(the_game(remake: true), %{meta_matchup: meta_matchup()})

      assert %Review{status: :remake, comparisons: [], hints: [], thin?: false} = review
    end

    test "without timeline only overall values (KDA)" do
      game =
        the_game(
          gold_diff_at_10: nil,
          gold_diff_at_15: nil,
          cs_diff_at_10: nil,
          cs_diff_at_15: nil,
          xp_diff_at_10: nil,
          xp_diff_at_15: nil,
          deaths_before_15: nil,
          kills: 0,
          deaths: 8,
          assists: 2
        )

      review = review(game, %{meta_matchup: meta_matchup(), meta_champion: meta_champion()})

      assert review.status == :no_timeline
      assert [%Comparison{key: :kda, verdict: :bad}] = review.comparisons

      assert [%Hint{key: :kda, text: "KDA: 0,3 – 2,8 unter dem Meta-Schnitt von Ahri (3,0)."}] =
               review.hints
    end
  end

  describe "absolute CS and deaths from own history" do
    defp lane_game(match_id, ended_at, cs10, cs15) do
      %LaneGame{
        match_id: match_id,
        puuid: "me",
        champion_name: "Ahri",
        opponent_champion_name: "Zed",
        team_position: "MIDDLE",
        ended_at: ended_at,
        minutes: [%{minute: 10, cs: cs10}, %{minute: 15, cs: cs15}]
      }
    end

    test "CS at 10/15 from the lane phase against own lane games" do
      current = lane_game("EUW1_THE", @ended, 60, 100)

      past =
        for i <- 1..5,
            do: lane_game("OLD_#{i}", DateTime.add(@ended, -i * 3600, :second), 75, 110)

      review = review(the_game(), %{lane_game: current, lane_history: [current | past]})

      assert %Comparison{value: 60, reference: 75.0, verdict: :bad} = row(review, :cs_10)
      assert %Comparison{value: 100, verdict: :neutral} = row(review, :cs_15)

      assert Enum.any?(
               review.hints,
               &(&1.text == "CS bei 10 Min.: 60 – 15 unter deinem Schnitt mit Ahri (75).")
             )
    end

    test "deaths before minute 15: lower is better" do
      review = review(the_game(deaths_before_15: 3), %{history: history(5, deaths_before_15: 1)})

      assert %Comparison{higher_better?: false, verdict: :bad, delta: 2.0} =
               row(review, :deaths_before_15)
    end
  end

  describe "hint priority" do
    test "at most three improvement hints, biggest deviation first, no strength then" do
      game =
        the_game(
          gold_diff_at_10: -1000,
          cs_diff_at_10: -14,
          xp_diff_at_10: -350,
          gold_diff_at_15: -500,
          cs_diff_at_15: 30
        )

      review = review(game, %{meta_matchup: meta_matchup()})

      assert [:gold_diff_10, :cs_diff_10, :gold_diff_15] == Enum.map(review.hints, & &1.key)
      assert Enum.all?(review.hints, &(&1.kind == :improve))
    end

    test "all within the thresholds: no hints" do
      review = review(the_game(), %{meta_matchup: meta_matchup()})
      assert review.comparisons != []
      assert review.hints == []
    end
  end

  describe "build comparison" do
    @items %{
      1056 => %{name: "Dorans Ring", finished: false},
      6655 => %{name: "Ludens Begleiter", finished: true},
      3157 => %{name: "Zhonyas Stundenglas", finished: true},
      3089 => %{name: "Rabadons Todeshaube", finished: true},
      4645 => %{name: "Schattenflamme", finished: true}
    }
    @runes %{8112 => %{name: "Elektrokution"}, 8229 => %{name: "Arkaner Komet"}}

    defp build(purchases, keystone \\ 8112) do
      %PlayerBuild{
        match_id: "EUW1_THE",
        puuid: "me",
        item_purchases: purchases,
        keystone: keystone
      }
    end

    defp builds_view(opts \\ []) do
      core = [
        %BuildRow{
          kind: :core,
          key: [6655, 4645, 3089],
          games: 230,
          wins: 129,
          win_rate: 56.0,
          share: 40.0,
          low_sample: false
        },
        %BuildRow{kind: :core, key: [6655], games: 900, win_rate: 50.0, low_sample: false}
      ]

      keystones = [
        %BuildRow{kind: :keystone, key: 8112, games: 300, win_rate: 54.0, low_sample: false}
      ]

      %BuildsView{
        champion: "Ahri",
        role: "MIDDLE",
        source: source(400),
        opponent: Keyword.get(opts, :opponent),
        opponent_source: Keyword.get(opts, :opponent_source),
        rows: %{core: core, keystone: keystones},
        vs_opponent: Keyword.get(opts, :vs_opponent, %{})
      }
    end

    defp inputs(build, view),
      do: %{build: build, meta_builds: view, items: @items, runes: @runes}

    test "own core differs from the most common full meta core → build hint" do
      review = review(the_game(), inputs(build([1056, 6655, 3157, 3089]), builds_view()))

      assert %{own: [6655, 3157, 3089], meta: [6655, 4645, 3089], matches?: false} =
               review.build.core

      assert review.build.core.own_label ==
               "Ludens Begleiter → Zhonyas Stundenglas → Rabadons Todeshaube"

      assert %{matches?: true, own_label: "Elektrokution"} = review.build.keystone
      assert review.build.source == "Meta Silber/Gold · Patch 16.24 · 400 Spiele"

      assert [%Hint{kind: :build, key: :core, text: text}] = review.hints

      assert text ==
               "Dein Kern (Ludens Begleiter → Zhonyas Stundenglas → Rabadons Todeshaube) weicht " <>
                 "vom häufigsten Meta-Kern ab (Ludens Begleiter → Schattenflamme → " <>
                 "Rabadons Todeshaube, 56 % Winrate in 230 Spielen)."
    end

    test "same items in a different order count as the same core; keystone differs" do
      review =
        review(the_game(), inputs(build([3089, 4645, 6655], 8229), builds_view()))

      assert review.build.core.matches?
      assert [%Hint{key: :keystone, text: text}] = review.hints
      assert text =~ "Deine Rune (Arkaner Komet) weicht von der häufigsten Meta-Wahl ab"
      assert text =~ "(Elektrokution, 54 % Winrate in 300 Spielen)"
    end

    test "fewer than three items are compared with the first meta items" do
      review = review(the_game(), inputs(build([6655]), builds_view()))
      assert %{own: [6655], matches?: true} = review.build.core
    end

    test "meta core against this opponent when there is enough data" do
      vs = %{
        core: [
          %BuildRow{
            kind: :core,
            key: [6655, 3157, 3089],
            games: 40,
            win_rate: 60.0,
            low_sample: false
          }
        ]
      }

      view = builds_view(opponent: "Zed", opponent_source: source(40), vs_opponent: vs)
      review = review(the_game(), inputs(build([6655, 3157, 3089]), view))

      assert %{vs_opponent?: true, matches?: true, games: 40} = review.build.core

      thin =
        builds_view(
          opponent: "Zed",
          opponent_source: source(5, low_sample?: true),
          vs_opponent: vs
        )

      assert %{vs_opponent?: false} = review(the_game(), inputs(build([6655]), thin)).build.core
    end

    test "no build comparison without own items/keystone or meta data" do
      assert review(the_game(), inputs(build([1056], nil), builds_view())).build == nil
      assert review(the_game(), inputs(build([6655]), nil)).build == nil
    end
  end

  describe "helpers" do
    test "latest_game/1 skips remakes" do
      old = game(ended_at: ~U[2026-12-01 10:00:00Z])
      remake = game(ended_at: ~U[2026-12-03 10:00:00Z], remake: true)
      newest = game(ended_at: ~U[2026-12-02 10:00:00Z])

      assert Core.latest_game([old, remake, newest]) == newest
      assert Core.latest_game([remake]) == nil
      assert Core.latest_game([]) == nil
    end

    test "game_ended?/2 only on the switch from in game to something else" do
      assert Core.game_ended?(:in_game, :not_in_game)
      assert Core.game_ended?(:in_game, :other_player)
      refute Core.game_ended?(:in_game, :in_game)
      refute Core.game_ended?(:checking, :not_in_game)
      refute Core.game_ended?(:not_in_game, :in_game)
    end

    test "format/3" do
      assert Core.format(1234.4) == "1.234"
      assert Core.format(-12) == "-12"
      assert Core.format(12, 0, signed: true) == "+12"
      assert Core.format(0.04, 1, signed: true) == "0,0"
      assert Core.format(2.75, 1) == "2,8"
      assert Core.format(nil) == "–"
    end

    test "version/2 falls back without a usable patch" do
      assert Core.version(game(patch: "16.3"), "x") == "16.3.1"
      assert Core.version(game(patch: nil), "x") == "x"
    end
  end
end
