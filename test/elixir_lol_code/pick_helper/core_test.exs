defmodule ElixirLolCode.PickHelper.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Meta.{MatchupView, Source}
  alias ElixirLolCode.PickHelper.{Core, Counter, Pick, Result}

  defp view(champion, opponent, games, wins, role \\ "TOP") do
    %MatchupView{
      champion: champion,
      role: role,
      opponent: opponent,
      source: %Source{patches: ["16.24"], tiers: ~w(SILVER GOLD), games: games, min_games: 30},
      games: games,
      wins: wins,
      win_rate: Float.round(wins / games * 100, 1)
    }
  end

  defp games(champion, n, wins, attrs \\ []) do
    for i <- 1..n//1 do
      game(Keyword.merge([champion_name: champion, team_position: "TOP", win: i <= wins], attrs))
    end
  end

  defp pick(versus, meta, opts \\ []) do
    Core.pick(%{
      champion: "Garen",
      opponent: "Yasuo",
      role: "TOP",
      versus: versus,
      champion_record: Keyword.get(opts, :champion_record, {0, 0}),
      baseline: Keyword.get(opts, :baseline),
      meta: meta
    })
  end

  describe "pick/1 – blending own matchup record with the meta duel" do
    test "0 own games → the meta value" do
      p = pick({0, 0}, view("Garen", "Yasuo", 400, 216))

      assert %Pick{score: 54.0, meta_weight: 1.0, meta_games: 400} = p
      assert p.own_weight == 0.0
      assert p.meta_win_rate == 54.0
      assert p.matchup.value == 54.0
      assert p.comfort == 0.0
    end

    test "few own games → the meta dominates" do
      # (3 · 100 + 20 · 54) / (4 + 20) = 57,5
      p = pick({3, 4}, view("Garen", "Yasuo", 400, 216))
      assert p.score == 57.5
      assert p.own_weight == 0.17 and p.meta_weight == 0.83
      assert {p.own_wins, p.own_games} == {3, 4}
    end

    test "many own games → own data dominates" do
      # (20 · 100 + 20 · 54) / (80 + 20) = 30,8
      p = pick({20, 80}, view("Garen", "Yasuo", 400, 216))
      assert p.score == 30.8
      assert p.own_weight == 0.8
    end

    test "without meta data: own record for display, 50 % as prior for the score" do
      p = pick({2, 2}, nil)

      assert p.matchup.value == 100.0
      # (2 · 100 + 20 · 50) / 22 = 54,5
      assert p.score == 54.5
      assert p.meta_win_rate == nil and p.meta_source == nil
      assert p.own_weight == 1.0 and p.meta_weight == 0.0
    end
  end

  describe "comfort" do
    test "own strength on the champion vs. the role average, shrunk and weighted" do
      # (18 · 100 + 20 · 50) / 50 = 56 → +6 · 0,5 = +3
      assert Core.comfort(18, 30, 50.0) == 3.0
      # 2 von 3: (200 + 1000) / 23 = 52,2 → +1,1
      assert Core.comfort(2, 3, 50.0) == 1.1
      # schwächer als der Schnitt → Abzug
      assert Core.comfort(8, 20, 50.0) == -2.5
    end

    test "is capped and zero without games or baseline" do
      assert Core.comfort(200, 200, 50.0) == 4.0
      assert Core.comfort(0, 200, 50.0) == -4.0
      assert Core.comfort(0, 0, 50.0) == 0.0
      assert Core.comfort(3, 5, nil) == 0.0
    end

    test "is added to the matchup value" do
      p =
        pick({0, 0}, view("Garen", "Yasuo", 400, 216), champion_record: {18, 30}, baseline: 50.0)

      assert p.comfort == 3.0
      assert p.score == 57.0
      assert {p.champion_wins, p.champion_games, p.baseline} == {18, 30, 50.0}
    end
  end

  describe "build/1" do
    setup do
      own =
        games("Garen", 10, 5) ++
          games("Garen", 3, 1, opponent_champion_name: "Yasuo") ++
          games("Darius", 2, 2, opponent_champion_name: "Yasuo") ++
          games("Malphite", 2, 1) ++
          games("Ahri", 5, 5, team_position: "MIDDLE", opponent_champion_name: "Yasuo") ++
          games("Teemo", 1, 1, remake: true)

      %{games: own}
    end

    test "pool list: every champion played in the role, sorted by the combined score", %{
      games: own
    } do
      meta = [
        view("Malphite", "Yasuo", 412, 231),
        view("Garen", "Yasuo", 380, 198),
        view("Darius", "Yasuo", 300, 141)
      ]

      result =
        Core.build(%{
          games: own,
          opponent: "Yasuo",
          role: "TOP",
          role_source: :chosen,
          meta_matchups: meta
        })

      assert %Result{role: "TOP", role_source: :chosen, meta?: true} = result
      assert Enum.map(result.picks, & &1.champion) == ["Malphite", "Darius", "Garen"]

      garen = Enum.find(result.picks, &(&1.champion == "Garen"))
      assert {garen.own_wins, garen.own_games} == {1, 3}
      assert {garen.champion_wins, garen.champion_games} == {6, 13}
      assert garen.meta_games == 380
    end

    test "without meta data: own data only, ranked with the prior", %{games: own} do
      result = Core.build(%{games: own, opponent: "Yasuo", role: "TOP", meta_matchups: []})

      refute result.meta?
      assert result.counters == []
      assert [%Pick{champion: "Darius"} | _] = result.picks
      assert Enum.all?(result.picks, &is_nil(&1.meta_win_rate))
    end

    test "no role → empty result" do
      assert %Result{picks: [], counters: [], role: nil} =
               Core.build(%{games: [], opponent: "Yasuo", role: nil})
    end
  end

  describe "counters/4" do
    test "strong meta counters with enough games that you (almost) never play" do
      own =
        games("Garen", 3, 2) ++
          games("Darius", 2, 1) ++ games("Nasus", 1, 0, team_position: "MIDDLE")

      meta = [
        view("Malphite", "Yasuo", 412, 231),
        view("Garen", "Yasuo", 400, 240),
        view("Darius", "Yasuo", 300, 165),
        view("Nasus", "Yasuo", 200, 116),
        view("Poppy", "Yasuo", 40, 30),
        view("Teemo", "Yasuo", 500, 255),
        view("Yasuo", "Yasuo", 100, 60),
        view("Jax", "Yasuo", 120, 66),
        view("Pantheon", "Yasuo", 90, 50),
        view("Renekton", "Yasuo", 60, 33)
      ]

      counters = Core.counters(own, "Yasuo", "TOP", meta)

      # Garen (3 eigene Spiele), Poppy (< 50 Meta-Spiele), Teemo (51 % < 52 %) und der
      # Spiegel fehlen; Renekton fällt als 6. heraus. Nasus zählt nur Spiele in der Rolle (0).
      assert Enum.map(counters, & &1.champion) == ~w(Nasus Malphite Darius Pantheon Jax)

      assert [%Counter{champion: "Nasus", own_games: 0}, malphite | _] = counters
      assert %Counter{meta_win_rate: 56.1, meta_games: 412, own_games: 0} = malphite

      darius = Enum.find(counters, &(&1.champion == "Darius"))
      assert {darius.own_wins, darius.own_games} == {1, 2}
      # vorsichtig: (165 · 100 + 20 · 50) / 320 = 54,7
      assert darius.score == 54.7
    end

    test "Riot spellings become Data Dragon ids (icons, names, lookups)" do
      meta = [view("FiddleSticks", "Yasuo", 300, 180)]
      names = %{"Fiddlesticks" => "Fiddlesticks", "Yasuo" => "Yasuo"}

      assert [%Counter{champion: "Fiddlesticks", own_games: 1}] =
               Core.counters(games("FiddleSticks", 1, 1), "Yasuo", "TOP", meta, names)

      assert [%Pick{champion: "Fiddlesticks"}] =
               Core.picks(games("FiddleSticks", 2, 1), "Yasuo", "TOP", [], names)
    end

    test "no meta data → no counters" do
      assert Core.counters(games("Garen", 1, 1), "Yasuo", "TOP", []) == []
    end
  end

  describe "role/4" do
    test "chosen > meta role of the opponent > own role against him > main role" do
      own =
        games("Ahri", 5, 3, team_position: "MIDDLE") ++
          games("Garen", 2, 1, opponent_champion_name: "Yasuo")

      assert Core.role(own, "Yasuo", "JUNGLE", "MIDDLE") == {"JUNGLE", :chosen}
      assert Core.role(own, "Yasuo", "", "MIDDLE") == {"MIDDLE", :meta}
      assert Core.role(own, "yasuo", nil, nil) == {"TOP", :matchups}
      assert Core.role(own, "Zed", nil, nil) == {"MIDDLE", :main_role}
      assert Core.role([], "Zed", nil, nil) == {nil, nil}
    end
  end
end
