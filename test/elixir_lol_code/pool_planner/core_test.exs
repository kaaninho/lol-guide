defmodule ElixirLolCode.PoolPlanner.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Meta.{MatchupView, Source}
  alias ElixirLolCode.PoolPlanner.{Candidate, Cell, Combo, Core, Opponent, Plan}

  defp view(champion, opponent, games, win_rate) do
    wins = round(games * win_rate / 100)

    %MatchupView{
      champion: champion,
      role: "TOP",
      opponent: opponent,
      source: %Source{patches: ["16.24"], tiers: ~w(SILVER GOLD), games: games, min_games: 30},
      games: games,
      wins: wins,
      win_rate: Float.round(wins / games * 100, 1)
    }
  end

  defp games(champion, opponent, n, wins) do
    for i <- 1..n//1 do
      game(
        champion_name: champion,
        team_position: "TOP",
        opponent_champion_name: opponent,
        win: i <= wins
      )
    end
  end

  defp opponents(list) do
    total = list |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    for {champion, f} <- list,
        do: %Opponent{champion: champion, frequency: f * 1.0, weight: f / total}
  end

  defp cand(champion, scores, kind \\ :pool) do
    cells =
      Map.new(scores, fn {opp, score} ->
        {String.downcase(opp), %Cell{champion: champion, opponent: opp, score: score}}
      end)

    %Candidate{champion: champion, kind: kind, cells: cells}
  end

  describe "opponents/3 – who you meet in the role" do
    test "blends own encounters with half the meta pick rate (k = 20), top first" do
      # 20 Top-Spiele: 10 gegen Darius, 10 gegen Garen; Meta: Darius 10 %, Yasuo 30 %.
      own = games("Ornn", "Darius", 10, 5) ++ games("Ornn", "Garen", 10, 5)
      rates = %{"Darius" => 10.0, "Yasuo" => 30.0}

      assert [darius, garen, yasuo] = Core.opponents(own, "TOP", rates)

      # Darius: (10·100 + 20·5) / 40 = 27,5; Garen: 1000 / 40 = 25; Yasuo: 20·15 / 40 = 7,5
      assert %Opponent{champion: "Darius", own_games: 10, frequency: 27.5} = darius
      assert %Opponent{champion: "Garen", frequency: 25.0, pick_rate: nil} = garen
      assert %Opponent{champion: "Yasuo", frequency: 7.5, own_games: 0} = yasuo
      assert_in_delta darius.weight + garen.weight + yasuo.weight, 1.0, 1.0e-9
      assert_in_delta darius.weight, 27.5 / 60, 1.0e-9
    end

    test "without meta pick rates only own encounters count; other roles are ignored" do
      own =
        games("Ornn", "Darius", 3, 1) ++
          games("Ornn", "Garen", 1, 1) ++
          [game(team_position: "MIDDLE", opponent_champion_name: "Zed")]

      assert [%{champion: "Darius", frequency: 75.0}, %{champion: "Garen", frequency: 25.0}] =
               Core.opponents(own, "TOP", %{})

      assert Core.opponents(own, nil, %{}) == []
    end

    test "at most 20 opponents" do
      rates = for i <- 1..30, into: %{}, do: {"Champ#{i}", i * 1.0}
      list = Core.opponents([], "TOP", rates)
      assert length(list) == 20
      assert hd(list).champion == "Champ30"
    end
  end

  describe "evaluate/2 – coverage of a combination" do
    test "weighted share of opponents with at least one champion ≥ 50 %, average best, gaps" do
      opps = opponents([{"Yasuo", 50}, {"Zed", 30}, {"Darius", 20}])
      garen = cand("Garen", %{"Yasuo" => 55.0, "Zed" => 45.0, "Darius" => 40.0})
      ornn = cand("Ornn", %{"Yasuo" => 48.0, "Zed" => 52.0})

      assert %Combo{coverage: 50.0, gaps: ["Zed", "Darius"]} = Core.evaluate([garen], opps)

      combo = Core.evaluate([garen, ornn], opps)
      assert combo.coverage == 80.0
      assert combo.gaps == ["Darius"]
      # Ø bester: 0,5·55 + 0,3·52 + 0,2·40 = 51,1
      assert combo.average == 51.1
      assert combo.best == %{"yasuo" => "Garen", "zed" => "Ornn", "darius" => "Garen"}
    end

    test "unknown cells never cover and are left out of the average" do
      opps = opponents([{"Yasuo", 50}, {"Zed", 50}])
      garen = cand("Garen", %{"Yasuo" => 60.0, "Zed" => nil})

      assert %Combo{coverage: 50.0, average: 60.0, gaps: ["Zed"]} = Core.evaluate([garen], opps)
      assert %Combo{coverage: +0.0, average: nil} = Core.evaluate([cand("X", %{})], opps)
    end
  end

  describe "cell/4 – the pick helper's score" do
    setup do
      %{
        context: %{
          role: "TOP",
          meta: %{
            {"garen", "yasuo"} => view("Garen", "Yasuo", 400, 54.0),
            {"garen", "zed"} => view("Garen", "Zed", 5, 80.0)
          },
          versus: %{{"garen", "darius"} => {2, 4}},
          baseline: nil
        }
      }
    end

    test "meta only, own record only (prior 50), thin meta ignored, mirror unknown", %{
      context: context
    } do
      assert %Cell{score: 54.0, meta_games: 400} = Core.cell("Garen", "Yasuo", {0, 0}, context)
      # (2·100 + 20·50) / 24 = 50,0
      assert %Cell{score: 50.0, own_games: 4} = Core.cell("Garen", "Darius", {0, 0}, context)
      assert %Cell{score: nil} = Core.cell("Garen", "Zed", {0, 0}, context)
      assert %Cell{score: nil} = Core.cell("Garen", "Garen", {0, 0}, context)
      assert %Cell{score: nil} = Core.cell("Garen", "Teemo", {0, 0}, context)
    end
  end

  describe "plan/1" do
    # Pool: Garen (gut gegen Yasuo), Ornn (gut gegen Zed), Teemo (gut gegen Darius, schlecht
    # sonst), Darius-Häufigkeit am kleinsten. Neu: Malphite (Meta gut gegen Yasuo, Zed, Darius).
    setup do
      own =
        games("Garen", "Yasuo", 6, 5) ++
          games("Ornn", "Zed", 6, 5) ++
          games("Teemo", "Darius", 3, 3) ++
          games("Malphite", "Yasuo", 1, 1)

      opps = opponents([{"Yasuo", 40}, {"Zed", 30}, {"Darius", 20}, {"Riven", 10}])

      meta = [
        view("Garen", "Yasuo", 300, 52.0),
        view("Garen", "Zed", 300, 47.0),
        view("Garen", "Darius", 300, 45.0),
        view("Garen", "Riven", 300, 46.0),
        view("Ornn", "Yasuo", 300, 46.0),
        view("Ornn", "Zed", 300, 51.0),
        view("Ornn", "Darius", 300, 44.0),
        view("Teemo", "Darius", 300, 53.0),
        view("Teemo", "Yasuo", 300, 40.0),
        view("Malphite", "Yasuo", 300, 56.0),
        view("Malphite", "Zed", 300, 55.0),
        view("Malphite", "Darius", 300, 49.0),
        view("Malphite", "Riven", 300, 54.0),
        view("Kayle", "Riven", 300, 51.0)
      ]

      %{
        input: %{
          games: own,
          role: "TOP",
          role_source: :chosen,
          opponents: opps,
          meta_matchups: meta,
          meta_games: 5000
        }
      }
    end

    test "pool vs new candidates, best duo and trio only from the pool", %{input: input} do
      plan = Core.plan(input)

      assert %Plan{role: "TOP", role_source: :chosen, threshold: 50.0} = plan

      assert plan.candidates |> Enum.filter(&(&1.kind == :pool)) |> Enum.map(& &1.champion) ==
               ["Garen", "Ornn", "Teemo"]

      # Malphite wurde nur 1× gespielt → neuer Kandidat; Kayle auch (nur Riven-Daten).
      assert [%Candidate{champion: "Malphite", own_games: 1} | _] =
               Enum.filter(plan.candidates, &(&1.kind == :new))

      assert [%Combo{champions: ["Garen", "Ornn", "Teemo"], new: nil} = trio] =
               plan.pool_combos[3]

      assert trio.coverage == 90.0
      assert trio.gaps == ["Riven"]

      assert [%Combo{champions: ["Garen", "Ornn"], coverage: 70.0} | _] = plan.pool_combos[2]
    end

    test "best combos with exactly one new champion and the learn suggestion", %{input: input} do
      plan = Core.plan(input)

      assert [%Combo{new: "Malphite", coverage: 100.0} = best | _] = plan.new_combos[3]
      assert "Malphite" in best.champions
      assert Enum.count(best.champions) == 3

      assert [%Combo{new: "Malphite", gain: 10.0, closes: ["Riven"]} = learn | _] = plan.learn

      assert Core.learn_text(learn, %{}) =~
               "Lerne Malphite: schließt Lücken gegen Riven (+10 % Abdeckung)"

      # Malphite (Yasuo, Zed, Riven) + Teemo (Darius) deckt alles ab.
      assert [%Combo{champions: ["Teemo", "Malphite"], coverage: 100.0}] =
               Enum.take(plan.new_combos[2], 1)
    end

    test "honest about thin data", %{input: input} do
      plan = Core.plan(%{input | meta_games: 400})
      assert plan.thin?
      assert Enum.any?(plan.hints, &(&1 =~ "Wenig Meta-Daten für die Rolle (400 Spiele)"))
      assert Enum.any?(plan.hints, &(&1 =~ "Nur 16 eigene Spiele in der Rolle"))

      bare =
        Core.plan(%{
          input
          | meta_matchups: [],
            meta_games: 0,
            games: games("Garen", "Yasuo", 3, 2)
        })

      assert Enum.any?(bare.hints, &(&1 =~ "Keine Meta-Daten"))
      assert Enum.any?(bare.hints, &(&1 =~ "nur einen Champion"))
      assert Enum.any?(bare.hints, &(&1 =~ "fehlen Daten"))
      assert bare.pool_combos == %{2 => [], 3 => []}
      assert bare.learn == []
    end

    test "summary parts with tones", %{input: input} do
      plan = Core.plan(input)

      assert [
               %{tone: :positive, text: "Bestes Trio: Garen, Ornn, Teemo deckt 90 % ab"},
               %{tone: :negative, text: "Lücken: Riven"},
               %{tone: :positive, text: "Lerne Malphite: +10 %"},
               # nur 16 eigene Spiele in der Rolle
               %{tone: :neutral, text: "dünne Daten"}
             ] = Core.summary(plan, %{"Garen" => "Garen"})

      assert [%{text: "Keine Rolle mit eigenen Spielen."}] =
               Core.summary(Core.plan(%{games: [], role: nil, opponents: []}), %{})
    end
  end

  test "role: chosen, else main role, else none" do
    assert Core.role([], "JUNGLE") == {"JUNGLE", :chosen}
    assert Core.role(games("Garen", "Yasuo", 2, 1), nil) == {"TOP", :main_role}
    assert Core.role([], "") == {nil, nil}
  end

  test "combinations/2" do
    assert Core.combinations([1, 2, 3], 2) == [[1, 2], [1, 3], [2, 3]]
    assert Core.combinations([1], 2) == []
    assert Core.combinations([1, 2], 0) == [[]]
  end
end
