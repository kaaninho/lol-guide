defmodule ElixirLolCode.PickFeedback.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory, only: [game: 1]

  alias ElixirLolCode.ChampSelect.{Advice, Session, Suggestion}
  alias ElixirLolCode.PickFeedback.{Core, Pair, Snapshot, Tracker}
  alias ElixirLolCode.PickHelper.Blind

  @lock ~U[2026-12-20 18:00:00.000000Z]

  defp pick(champion, score),
    do: %Suggestion{champion: champion, win_rate: nil, basis: :matchup, score: score}

  defp counter(champion, score), do: %{champion: champion, score: score}

  defp advice(attrs \\ []) do
    struct!(
      %Advice{
        role: "MIDDLE",
        opponent: "Zed",
        picks: [pick("Lux", 55.0), pick("Ahri", 51.2), pick("Syndra", 49.0)],
        counters: [counter("Malzahar", 53.4)],
        bans: [pick("MonkeyKing", 3.1), pick("Yasuo", 2.0), pick("Fizz", 1.0), pick("Zoe", 0.5)]
      },
      attrs
    )
  end

  defp session(attrs) do
    struct!(%Session{role: "MIDDLE", my_champion: "Ahri", phase: :ban_pick}, attrs)
  end

  defp snap(attrs) do
    struct!(
      %Snapshot{
        puuid: "me",
        champion: "Ahri",
        locked_at: @lock,
        opponent: "Zed",
        suggestions: [%{champion: "Ahri", score: 55.0, kind: :pool}],
        rank: 1,
        score: 55.0,
        kind: :pool
      },
      attrs
    )
  end

  describe "suggestions/1" do
    test "merges pool picks and counters by score, at most five, with kinds" do
      shown =
        Core.suggestions(
          advice(
            picks: [
              pick("Lux", 55.0),
              pick("Ahri", 51.2),
              pick("Syndra", 49.0),
              pick("Zoe", 48.0),
              pick("Orianna", 47.0)
            ]
          )
        )

      assert Enum.map(shown, &{&1.champion, &1.kind}) == [
               {"Lux", :pool},
               {"Malzahar", :counter},
               {"Ahri", :pool},
               {"Syndra", :pool},
               {"Zoe", :pool}
             ]
    end

    test "blind picks and a kind on the suggestion are kept" do
      advice = advice(counters: []) |> Map.put(:blind, [%{champion: "Galio", score: 60.0}])
      assert [%{champion: "Galio", kind: :blind} | _] = Core.suggestions(advice)

      tagged = advice(picks: [Map.put(pick("Lux", 55.0), :kind, :blind)], counters: [])
      assert [%{champion: "Lux", kind: :blind}] = Core.suggestions(tagged)
    end

    test "blind picks are read from the blind-pick result" do
      result = %Blind.Result{
        picks: [%Blind.Pick{champion: "Malphite", expected: 53.0, score: 53.4, safe: 52.0}]
      }

      advice = advice(picks: [], counters: []) |> Map.put(:blind, result)
      assert [%{champion: "Malphite", score: 53.4, kind: :blind}] = Core.suggestions(advice)
    end

    test "nil advice has none" do
      assert Core.suggestions(nil) == []
    end
  end

  describe "track/3" do
    test "records exactly once when the own pick is locked and suggestions are shown" do
      t0 = %Tracker{}
      {t1, nil} = Core.track(t0, session(locked?: false), advice())
      {t2, nil} = Core.track(t1, session(locked?: true), nil)
      {t3, %Snapshot{} = snapshot} = Core.track(t2, session(locked?: true), advice())
      {_t4, nil} = Core.track(t3, session(locked?: true), advice())

      assert snapshot.champion == "Ahri"
      assert snapshot.role == "MIDDLE"
      assert snapshot.opponent == "Zed"
      assert snapshot.rank == 3
      assert snapshot.score == 51.2
      assert snapshot.kind == :pool
      assert length(snapshot.suggestions) == 4
      assert snapshot.puuid == nil and snapshot.locked_at == nil
    end

    test "a counter pick gets the counter kind; a pick outside has no rank" do
      {_t, counter} =
        Core.track(%Tracker{}, session(locked?: true, my_champion: "Malzahar"), advice())

      assert {counter.rank, counter.kind, counter.score} == {2, :counter, 53.4}

      {_t, own} = Core.track(%Tracker{}, session(locked?: true, my_champion: "Viktor"), advice())
      assert {own.rank, own.kind, own.score} == {nil, nil, nil}
    end

    test "no snapshot without shown suggestions" do
      assert {%Tracker{recorded?: false}, nil} =
               Core.track(%Tracker{}, session(locked?: true), %Advice{})
    end

    test "own ban is compared with the ban suggestions shown before it" do
      {t1, nil} = Core.track(%Tracker{}, session(my_action: :ban), advice())
      assert t1.ban_shown == ["MonkeyKing", "Yasuo", "Fizz"]

      # nach dem Bann: neue Vorschläge ohne den gebannten Champion – zählen nicht mehr
      after_ban = advice(bans: [pick("Fizz", 1.0)])
      {t2, nil} = Core.track(t1, session(my_ban: "Yasuo"), after_ban)
      assert t2.ban == {"Yasuo", ["MonkeyKing", "Yasuo", "Fizz"]}

      {_t3, snapshot} = Core.track(t2, session(my_ban: "Yasuo", locked?: true), after_ban)
      assert {snapshot.ban, snapshot.ban_rank} == {"Yasuo", 2}
      assert snapshot.ban_suggestions == ["MonkeyKing", "Yasuo", "Fizz"]
    end

    test "ban outside the suggestions or seen only afterwards" do
      {t1, nil} = Core.track(%Tracker{}, session([]), advice())
      {_t, snapshot} = Core.track(t1, session(my_ban: "Teemo", locked?: true), advice())
      assert {snapshot.ban, snapshot.ban_rank} == {"Teemo", nil}

      # Seite erst nach dem Bann geöffnet → Bann-Vorschläge unbekannt
      {_t, late} = Core.track(%Tracker{}, session(my_ban: "Teemo", locked?: true), advice())
      assert {late.ban, late.ban_suggestions, late.ban_rank} == {"Teemo", [], nil}
    end
  end

  describe "replaces/2" do
    test "the latest snapshot of the last ten minutes is replaced" do
      old = snap(id: 1, locked_at: DateTime.add(@lock, -900))
      recent = snap(id: 2, locked_at: DateTime.add(@lock, -300))
      newest = snap(id: 3, locked_at: DateTime.add(@lock, -60))

      assert Core.replaces([old, recent, newest], @lock).id == 3
      assert Core.replaces([old], @lock) == nil
      assert Core.replaces([snap(id: 4, locked_at: DateTime.add(@lock, -600))], @lock).id == 4
      assert Core.replaces([], @lock) == nil
    end
  end

  describe "match/2" do
    test "same champion and game start shortly after the lock" do
      s = snap(id: 1)
      hit = game(match_id: "HIT", champion_name: "Ahri", started_at: DateTime.add(@lock, 240))

      other_champ =
        game(match_id: "LUX", champion_name: "Lux", started_at: DateTime.add(@lock, 240))

      too_late =
        game(match_id: "LATE", champion_name: "Ahri", started_at: DateTime.add(@lock, 721))

      assert [%Pair{game: %{match_id: "HIT"}}] = Core.match([s], [too_late, other_champ, hit])
    end

    test "window edges: 2 minutes before to 12 minutes after the lock" do
      s = snap(id: 1)
      edge_before = game(match_id: "B", started_at: DateTime.add(@lock, -120))
      edge_after = game(match_id: "A", started_at: DateTime.add(@lock, 720))
      outside = game(match_id: "O", started_at: DateTime.add(@lock, -121))

      assert [%Pair{game: %{match_id: "B"}}] = Core.match([s], [edge_before, outside])
      assert [%Pair{game: %{match_id: "A"}}] = Core.match([s], [edge_after])
      assert Core.match([s], [outside]) == []
    end

    test "champion names are compared normalized (Data Dragon vs. match-v5)" do
      s = snap(id: 1, champion: "Fiddlesticks")
      g = game(champion_name: "FiddleSticks", started_at: DateTime.add(@lock, 200))
      assert [%Pair{}] = Core.match([s], [g])
    end

    test "each game and snapshot is used once, the closest pair wins" do
      s1 = snap(id: 1, locked_at: @lock)
      s2 = snap(id: 2, locked_at: DateTime.add(@lock, 400))
      g = game(match_id: "G", started_at: DateTime.add(@lock, 500))

      assert [%Pair{snapshot: %{id: 2}}] = Core.match([s1, s2], [g])
    end

    test "games without start time or snapshots without time are ignored" do
      assert Core.match([snap(id: 1, locked_at: nil)], [game(started_at: @lock)]) == []
      assert Core.match([snap(id: 1)], [game(started_at: nil)]) == []
    end

    test "a remake claims its snapshot but is not counted" do
      s = snap(id: 1)
      remake = game(match_id: "R", remake: true, started_at: DateTime.add(@lock, 200))
      assert [%Pair{game: %{remake: true}} = pair] = Core.match([s], [remake])

      report = Core.evaluate([s], [pair])
      assert report.games == 0
    end
  end

  # n Spiele (wins gewonnen) mit Mitschrift-Attributen
  defp pairs(n, wins, attrs) do
    for i <- 1..n do
      %Pair{
        snapshot: snap(Keyword.put(attrs, :id, System.unique_integer([:positive]))),
        game: game(win: i <= wins, started_at: DateTime.add(@lock, i * 3600))
      }
    end
  end

  describe "evaluate/2" do
    test "too few games: every group says so and the summary counts towards 20" do
      p = pairs(5, 3, rank: 1)
      report = Core.evaluate(Enum.map(p, & &1.snapshot), p)

      assert report.games == 5
      assert Enum.all?(report.groups, &(not &1.stat.enough?))
      assert report.verdict == :too_few
      assert report.summary == [%{tone: :neutral, text: "Noch zu wenige Spiele (5/20)"}]
    end

    test "top 1 / top 3 / own picks, with Wilson lower bound" do
      p =
        pairs(20, 12, rank: 1, score: 55.0) ++
          pairs(5, 2, rank: 3, score: 51.0, kind: :counter) ++
          pairs(20, 8, rank: nil, score: nil, kind: nil)

      report = Core.evaluate(Enum.map(p, & &1.snapshot), p)
      groups = Map.new(report.groups, &{&1.key, &1.stat})

      assert {groups.top1.wins, groups.top1.games, groups.top1.win_rate} == {12, 20, 60.0}
      assert groups.top1.enough?
      assert groups.top1.confidence < 60.0 and groups.top1.confidence > 35.0
      assert {groups.top3.wins, groups.top3.games} == {14, 25}
      assert {groups.own.wins, groups.own.games, groups.own.win_rate} == {8, 20, 40.0}

      kinds = Map.new(report.by_kind, &{&1.kind, &1.stat})
      assert {kinds.pool.games, kinds.counter.games} == {20, 5}
      refute Map.has_key?(kinds, :blind)
      refute kinds.counter.enough?
      assert kinds.pool.enough?

      assert %{tone: :positive, text: "Vorschlag gespielt: 56 % (25)"} in report.summary
      assert %{tone: :negative, text: "Eigene Picks: 40 % (20)"} in report.summary
    end

    test "split by known lane opponent" do
      p =
        pairs(10, 6, rank: 1, opponent: "Zed") ++
          pairs(4, 1, rank: nil, opponent: "Zed") ++ pairs(3, 1, rank: 2, opponent: nil)

      report = Core.evaluate([], p)
      [known, unknown] = report.by_opponent

      assert known.known? and {known.followed.games, known.own.games} == {10, 4}
      assert known.followed.enough?
      assert not unknown.known? and {unknown.followed.games, unknown.own.games} == {3, 0}
    end

    test "calibration buckets and an optimistic verdict" do
      p =
        pairs(12, 2, rank: 1, score: 58.0) ++
          pairs(10, 2, rank: 1, score: 53.0) ++ pairs(3, 1, rank: 2, score: 47.0)

      report = Core.evaluate([], p)
      buckets = Map.new(report.calibration, &{&1.key, &1})

      assert {buckets.low.games, buckets.even.games, buckets.good.games, buckets.high.games} ==
               {3, 0, 10, 12}

      assert buckets.high.predicted == 58.0
      assert buckets.high.stat.win_rate == 16.7
      assert buckets.high.stat.enough?
      refute buckets.low.stat.enough?
      assert buckets.even.predicted == nil

      assert report.verdict == :optimistic
      assert Enum.any?(report.summary, &(&1.tone == :negative and &1.text =~ "zu optimistisch"))
    end

    test "fair and pessimistic verdicts" do
      fair = Core.evaluate([], pairs(30, 16, rank: 1, score: 54.0))
      assert fair.verdict == :fair
      assert %{tone: :neutral, text: "Scores passen zur echten Winrate"} in fair.summary

      pessimistic = Core.evaluate([], pairs(40, 32, rank: 1, score: 52.0))
      assert pessimistic.verdict == :pessimistic
    end

    test "bans: recommended share among bans with known suggestions" do
      snapshots = [
        snap(ban: "Zed", ban_suggestions: ["Zed"], ban_rank: 1),
        snap(ban: "Teemo", ban_suggestions: ["Zed"], ban_rank: nil),
        snap(ban: "Yasuo", ban_suggestions: [], ban_rank: nil),
        snap(ban: nil)
      ]

      assert Core.evaluate(snapshots, []).bans == %{total: 2, recommended: 1}
    end
  end

  describe "game_line/3" do
    test "followed, own pick and no snapshot" do
      followed = %Pair{snapshot: snap(rank: 1, score: 55.6), game: game(match_id: "F")}

      own = %Pair{
        snapshot:
          snap(
            champion: "Viktor",
            rank: nil,
            score: nil,
            kind: nil,
            suggestions: [%{champion: "MonkeyKing", score: 54.0, kind: :pool}],
            ban: "Zed",
            ban_suggestions: ["Zed"],
            ban_rank: 1
          ),
        game: game(match_id: "O")
      }

      counter = %Pair{
        snapshot: snap(rank: 2, score: 53.0, kind: :counter),
        game: game(match_id: "C")
      }

      pairs = [followed, own, counter]

      assert %{followed?: true, text: "Du bist dem Picker gefolgt (Rang 1, Score 56 %)", ban: nil} =
               Core.game_line(pairs, "F")

      assert %{
               followed?: false,
               text: "Eigener Pick, nicht empfohlen – Top-Vorschlag war Wukong (54 %)",
               ban: "Bann: Zed – empfohlen (Rang 1)"
             } = Core.game_line(pairs, "O", %{"MonkeyKing" => "Wukong"})

      assert Core.game_line(pairs, "C").text ==
               "Du bist dem Picker gefolgt (Rang 2, Score 53 %, Konter)"

      assert Core.game_line(pairs, "NONE") == nil
    end
  end
end
