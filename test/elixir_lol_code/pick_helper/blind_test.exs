defmodule ElixirLolCode.PickHelper.BlindTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Meta.{MatchupView, Source}
  alias ElixirLolCode.PickHelper.Blind
  alias ElixirLolCode.PickHelper.Blind.{Duel, Opponent, Pick, Result}
  alias ElixirLolCode.PickHelper.Core, as: PickScore

  defp view(champion, opponent, win_rate, games \\ 100) do
    %MatchupView{
      champion: champion,
      role: "MIDDLE",
      opponent: opponent,
      source: %Source{patches: ["16.24"], tiers: ~w(SILVER GOLD), games: games, min_games: 30},
      games: games,
      wins: round(win_rate * games / 100),
      win_rate: win_rate * 1.0
    }
  end

  defp games(champion, n, wins, attrs \\ []) do
    for i <- 1..n//1 do
      game(
        Keyword.merge([champion_name: champion, team_position: "MIDDLE", win: i <= wins], attrs)
      )
    end
  end

  defp opponent(champion, probability),
    do: %Opponent{champion: champion, probability: probability}

  defp probabilities(opponents), do: Enum.map(opponents, &{&1.champion, &1.probability})

  describe "opponents/4 – distribution of likely lane opponents" do
    test "meta pick rates only → normalized shares" do
      rates = %{"Ahri" => 20.0, "Yone" => 10.0, "Sylas" => 10.0}

      assert probabilities(Blind.opponents([], "MIDDLE", rates, [])) ==
               [{"Ahri", 50.0}, {"Sylas", 25.0}, {"Yone", 25.0}]
    end

    test "own encounters only (no meta) → own shares" do
      games =
        games("Lux", 3, 1, opponent_champion_name: "Zed") ++
          games("Lux", 1, 1, opponent_champion_name: "Yasuo")

      assert [
               %Opponent{champion: "Zed", probability: 75.0, own_games: 3, meta_pick_rate: nil},
               %Opponent{champion: "Yasuo", probability: 25.0}
             ] =
               Blind.opponents(games, "MIDDLE", %{}, [])
    end

    test "mixes own encounters with the meta (k = 20)" do
      # Meta: Ahri 75 %, Zed 25 %. Eigene: 10 Spiele gegen Zed.
      # Ahri = (0 + 20 · 0,75) / 30 = 0,5; Zed = (10 + 20 · 0,25) / 30 = 0,5
      games = games("Lux", 10, 5, opponent_champion_name: "Zed")
      rates = %{"Ahri" => 30.0, "Zed" => 10.0}

      assert [
               %Opponent{champion: "Zed", probability: 50.0, own_games: 10, meta_pick_rate: 10.0},
               %Opponent{champion: "Ahri", probability: 50.0, own_games: 0}
             ] =
               Blind.opponents(games, "MIDDLE", rates, [])
    end

    test "other roles and remakes do not count" do
      games =
        games("Lux", 2, 1, opponent_champion_name: "Zed") ++
          games("Lux", 5, 1, opponent_champion_name: "Garen", team_position: "TOP") ++
          games("Lux", 5, 1, opponent_champion_name: "Yasuo", remake: true)

      assert probabilities(Blind.opponents(games, "MIDDLE", %{}, [])) == [{"Zed", 100.0}]
    end

    test "banned and picked champions are excluded and the rest renormalized" do
      rates = %{"Ahri" => 20.0, "Yone" => 10.0, "Sylas" => 10.0}
      games = games("Lux", 2, 1, opponent_champion_name: "Ahri")

      assert probabilities(Blind.opponents(games, "MIDDLE", rates, ["ahri"])) ==
               [{"Sylas", 50.0}, {"Yone", 50.0}]
    end

    test "top 15 after the exclusion: the 16th most picked moves up" do
      rates = for i <- 1..20, into: %{}, do: {"C#{String.pad_leading("#{i}", 2, "0")}", 50.0 - i}

      opponents = Blind.opponents([], "MIDDLE", rates, ["C01"])
      assert length(opponents) == 15
      assert hd(opponents).champion == "C02"
      assert List.last(opponents).champion == "C16"
      assert_in_delta opponents |> Enum.map(& &1.probability) |> Enum.sum(), 100.0, 0.2
    end

    test "names are compared without case and punctuation" do
      games = games("Lux", 1, 1, opponent_champion_name: "FiddleSticks")
      rates = %{"Fiddlesticks" => 10.0, "KhaZix" => 10.0}

      opponents = Blind.opponents(games, "MIDDLE", rates, ["Kha'Zix"])
      assert [%Opponent{champion: "Fiddlesticks", probability: 100.0, own_games: 1}] = opponents
    end

    test "no role or no data → []" do
      assert Blind.opponents([], nil, %{"Ahri" => 10.0}, []) == []
      assert Blind.opponents([], "MIDDLE", %{}, []) == []
    end
  end

  # Lux: 60/40/50 gegen Ahri/Yone/Sylas (50/25/25 %), Malzahar 51/51/49.
  defp input(extra \\ %{}) do
    Map.merge(
      %{
        games: games("Lux", 4, 2) ++ games("Malzahar", 4, 2),
        role: "MIDDLE",
        opponents: [opponent("Ahri", 50.0), opponent("Yone", 25.0), opponent("Sylas", 25.0)],
        meta_against: %{
          "Ahri" => [view("Lux", "Ahri", 60), view("Malzahar", "Ahri", 51)],
          "Yone" => [view("Lux", "Yone", 40), view("Malzahar", "Yone", 51)],
          "Sylas" => [view("Lux", "Sylas", 50), view("Malzahar", "Sylas", 49)]
        },
        names: %{}
      },
      extra
    )
  end

  describe "build/1 – expected value, worst duel, spread and safety rank" do
    test "expected value, worst likely duel, spread and penalty" do
      %Result{picks: picks} = Blind.build(input())
      lux = Enum.find(picks, &(&1.champion == "Lux"))

      # E = 0,5 · 60 + 0,25 · 40 + 0,25 · 50 = 52,5
      assert %Pick{expected: 52.5, comfort: +0.0, score: 52.5, coverage: 100.0} = lux
      assert %Duel{opponent: "Yone", win_rate: 40.0, probability: 25.0, data?: true} = lux.worst
      # Strafe 0,4 · (50 − 40) = 4
      assert lux.penalty == 4.0 and lux.safe == 48.5
      # √(0,5 · 7,5² + 0,25 · 12,5² + 0,25 · 2,5²) = √68,75
      assert lux.spread == 8.3
      assert Enum.map(lux.duels, & &1.opponent) == ~w(Ahri Yone Sylas)
    end

    test "the safest blind pick beats a higher average with a hard counter" do
      %Result{picks: [first, second]} = Blind.build(input())

      # Malzahar: E = 50,5, schlechtestes Duell 49 % → Rang 50,1 > Lux 48,5
      assert %Pick{champion: "Malzahar", expected: 50.5, safe: 50.1} = first
      assert first.worst.opponent == "Sylas"
      assert second.champion == "Lux"
      assert second.expected > first.expected
    end

    test "reason names the average, the number of opponents and the worst duel" do
      %Result{picks: picks} = Blind.build(input(%{names: %{"Yone" => "Yone der Unvergessene"}}))
      lux = Enum.find(picks, &(&1.champion == "Lux"))

      assert lux.reason ==
               "Lux: Ø 53 % gegen die 3 häufigsten Mid-Gegner, schlechtestes Duell 40 % " <>
                 "(gegen Yone der Unvergessene)"
    end

    test "unlikely opponents (< 3 %) are not the worst duel" do
      opponents = [
        opponent("Ahri", 48.0),
        opponent("Yone", 25.0),
        opponent("Sylas", 25.0),
        opponent("Kassadin", 2.0)
      ]

      meta = Map.put(input().meta_against, "Kassadin", [view("Lux", "Kassadin", 30)])
      %Result{picks: picks} = Blind.build(input(%{opponents: opponents, meta_against: meta}))
      lux = Enum.find(picks, &(&1.champion == "Lux"))

      assert lux.worst.opponent == "Yone"
      assert Enum.any?(lux.duels, &(&1.opponent == "Kassadin" and &1.win_rate == 30.0))
    end

    test "own record against an opponent is blended in (pick helper formula)" do
      # Lux 3/3 gegen Yone: (300 + 20 · 40) / 23 = 47,8
      games = input().games ++ games("Lux", 3, 3, opponent_champion_name: "Yone")
      %Result{picks: picks} = Blind.build(input(%{games: games}))
      yone = picks |> Enum.find(&(&1.champion == "Lux")) |> Map.fetch!(:duels) |> Enum.at(1)

      assert %Duel{opponent: "Yone", win_rate: 47.8, own_wins: 3, own_games: 3, meta_games: 100} =
               yone
    end

    test "comfort of the pick helper is added to the score" do
      games = games("Lux", 20, 16) ++ games("Malzahar", 20, 6)
      %Result{picks: picks} = Blind.build(input(%{games: games}))
      lux = Enum.find(picks, &(&1.champion == "Lux"))

      comfort = PickScore.comfort(16, 20, PickScore.baseline(games, "MIDDLE"))
      assert comfort > 1.0
      assert lux.comfort == comfort
      assert lux.score == Float.round(52.5 + comfort, 1)
      assert lux.reason =~ "· Comfort +"
    end

    test "missing data counts as 50 % and is reported as thin coverage" do
      %Result{picks: picks} =
        Blind.build(input(%{meta_against: %{"Ahri" => [view("Lux", "Ahri", 60)]}}))

      lux = Enum.find(picks, &(&1.champion == "Lux"))

      assert lux.expected == 55.0
      assert lux.coverage == 50.0
      refute lux.reason =~ "mit Daten"

      malzahar = Enum.find(picks, &(&1.champion == "Malzahar"))
      assert malzahar.coverage == 0.0
      assert malzahar.reason =~ "nur 0 % der Gegner mit Daten"
      assert Enum.all?(malzahar.duels, &(&1.win_rate == 50.0 and not &1.data?))
    end

    test "mirror duel counts as 50 %" do
      games = input().games ++ games("Ahri", 6, 3)
      %Result{picks: picks} = Blind.build(input(%{games: games}))
      ahri = Enum.find(picks, &(&1.champion == "Ahri"))

      assert %Duel{opponent: "Ahri", win_rate: 50.0, data?: true} = hd(ahri.duels)
    end

    test "unavailable champions are no candidates" do
      %Result{picks: picks} = Blind.build(input(%{unavailable: ["malzahar"]}))
      assert Enum.map(picks, & &1.champion) == ["Lux"]
    end

    test "no opponents → no picks and no texts" do
      assert %Result{picks: [], prediction: nil, focus: nil, focus_text: nil} =
               Blind.build(input(%{opponents: [], focus: "Lux"}))
    end

    test "no role → empty result" do
      assert %Result{role: nil, picks: []} = Blind.build(%{games: [], role: nil})
    end
  end

  describe "prediction and focus texts" do
    test "prediction names the three most likely opponents" do
      %Result{prediction: text} =
        Blind.build(
          input(%{
            opponents: [
              opponent("Ahri", 40.0),
              opponent("MonkeyKing", 30.0),
              opponent("Sylas", 20.0),
              opponent("Yone", 10.0)
            ],
            names: %{"MonkeyKing" => "Wukong"}
          })
        )

      assert text == "Wahrscheinlich gegen dich: Ahri 40 %, Wukong 30 %, Sylas 20 %"

      assert Blind.prediction([opponent("Ahri", 0.4)], %{}) ==
               "Wahrscheinlich gegen dich: Ahri < 1 %"
    end

    test "focus on a pool champion: worst likely opponent and average" do
      %Result{focus: focus, focus_text: text} = Blind.build(input(%{focus: "Lux"}))

      assert focus.champion == "Lux"
      assert text == "Mit Lux: schlimmster wahrscheinlicher Gegner Yone 40 %, Ø 53 %"
    end

    test "focus on a champion outside the pool is evaluated too" do
      meta = Map.update!(input().meta_against, "Sylas", &[view("Annie", "Sylas", 44) | &1])

      %Result{focus: focus, focus_text: text, picks: picks} =
        Blind.build(input(%{focus: "Annie", meta_against: meta}))

      refute Enum.any?(picks, &(&1.champion == "Annie"))
      assert %Pick{champion: "Annie", champion_games: 0, expected: 48.5} = focus
      assert text == "Mit Annie: schlimmster wahrscheinlicher Gegner Sylas 44 %, Ø 49 %"
    end

    test "focus without a likely opponent names only the average" do
      pick = %Pick{champion: "Lux", expected: 52.0, score: 52.0, safe: 52.0, worst: nil}
      assert Blind.focus_text(pick, %{}) == "Mit Lux: Ø 52 % gegen die wahrscheinlichen Gegner"
    end
  end
end
