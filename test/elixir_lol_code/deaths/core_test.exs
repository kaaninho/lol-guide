defmodule ElixirLolCode.Deaths.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.DeathsFixtures

  alias ElixirLolCode.Deaths.{Analysis, Core, Death, GameDeaths}

  describe "area/3 for the blue side (base bottom left)" do
    test "bases, lanes, river and jungles" do
      assert Core.area(500, 500, 100) == :own_base
      assert Core.area(14_000, 14_000, 100) == :enemy_base
      assert Core.area(1000, 8000, 100) == :own_top
      assert Core.area(5000, 13_500, 100) == :enemy_top
      assert Core.area(8000, 1000, 100) == :own_bot
      assert Core.area(13_500, 5000, 100) == :enemy_bot
      assert Core.area(6000, 6200, 100) == :own_mid
      assert Core.area(8500, 8300, 100) == :enemy_mid
      assert Core.area(5000, 9800, 100) == :river
      assert Core.area(9800, 5000, 100) == :river
      assert Core.area(4000, 8000, 100) == :own_jungle
      assert Core.area(10_000, 7000, 100) == :enemy_jungle
    end

    test "without position" do
      assert Core.area(nil, nil, 100) == :unknown
      assert Core.area(nil, 5, 200) == :unknown
    end

    test "unknown side counts as blue" do
      assert Core.area(500, 500, nil) == :own_base
    end
  end

  describe "area/3 for the red side (base top right)" do
    test "own and enemy are swapped, lanes keep their name" do
      assert Core.area(14_000, 14_000, 200) == :own_base
      assert Core.area(500, 500, 200) == :enemy_base
      # Top-Lane: oberer Rand liegt diesseits des Flusses für Rot
      assert Core.area(5000, 13_500, 200) == :own_top
      assert Core.area(1000, 8000, 200) == :enemy_top
      assert Core.area(13_500, 5000, 200) == :own_bot
      assert Core.area(8000, 1000, 200) == :enemy_bot
      assert Core.area(8500, 8300, 200) == :own_mid
      assert Core.area(6000, 6200, 200) == :enemy_mid
      assert Core.area(5000, 9800, 200) == :river
      assert Core.area(10_000, 7000, 200) == :own_jungle
      assert Core.area(4000, 8000, 200) == :enemy_jungle
    end

    test "normalize/3 mirrors at the river diagonal" do
      assert Core.normalize(14_000, 14_000, 200) == {800, 800}
      assert Core.normalize(1000, 13_000, 200) == {1800, 13_800}
      assert Core.normalize(1000, 13_000, 100) == {1000, 13_000}
    end
  end

  test "phase/1: early < 14, mid 14–25, late > 25" do
    assert Core.phase(0) == :early
    assert Core.phase(13) == :early
    assert Core.phase(14) == :mid
    assert Core.phase(25) == :mid
    assert Core.phase(26) == :late
  end

  test "situation/1" do
    assert Core.situation(0) == :alone
    assert Core.situation(2) == :team
    assert Core.situation(nil) == :unknown
  end

  describe "derive/2" do
    setup do
      allies_home = %{}

      frames = [
        frame(0),
        frame(300_000, Map.put(allies_home, 1, {5000, 9800}), [
          kill(290_000, 6, 1, [7], {5000, 9800}),
          kill(295_000, 6, 2, [], {1000, 1000})
        ]),
        frame(900_000, %{1 => {6000, 6000}, 2 => {6100, 6100}, 3 => {9000, 9000}}, [
          kill(895_000, 1, 6, [], {6000, 6000})
        ]),
        frame(960_000, %{}, [kill(905_000, 7, 1, [8, 9], {6000, 6000})]),
        frame(1_620_000, %{}, [kill(1_600_000, 0, 1, [], {13_000, 13_000})]),
        frame(1_740_000, %{}, [kill(1_700_000, 8, 1, [], nil)])
      ]

      %{game: death_player_game(), timeline: timeline(frames)}
    end

    test "extracts every own death with facts", %{game: game, timeline: timeline} do
      assert {:ok, %GameDeaths{match_id: "EUW1_DEATH", puuid: "PUUID-ME", deaths: deaths}} =
               Core.derive(game, timeline)

      assert [river, mid, tower, no_pos] = deaths

      assert %Death{
               at_ms: 290_000,
               x: 5000,
               y: 9800,
               team_id: 100,
               killer_champion: "Zed",
               enemies: 2,
               allies_nearby: 0,
               traded: false
             } = river

      # nächster Frame 900_000 (5 s entfernt): Mitspieler 2 steht daneben, Kill 10 s davor
      assert %Death{at_ms: 905_000, enemies: 3, allies_nearby: 1, traded: true} = mid
      assert mid.killer_champion == "Enemy7"

      assert %Death{killer_champion: nil, enemies: 0, allies_nearby: 0} = tower
      assert %Death{x: nil, y: nil, allies_nearby: nil, enemies: 1} = no_pos
    end

    test "classify/1 adds phase, area and situation", %{game: game, timeline: timeline} do
      {:ok, %{deaths: deaths}} = Core.derive(game, timeline)

      assert [
               %{minute: 4, phase: :early, area: :river, situation: :alone},
               %{minute: 15, phase: :mid, area: :own_mid, situation: :team, traded: true},
               %{minute: 26, phase: :late, area: :enemy_base},
               %{phase: :late, area: :unknown, situation: :unknown}
             ] = Enum.map(deaths, &Core.classify/1)
    end

    test "red side: team from the game, mirrored classification" do
      game = death_player_game(team_id: 200)
      timeline = timeline([frame(60_000, %{}, [kill(50_000, 6, 1, [], {14_000, 14_000})])])

      assert {:ok, %{deaths: [%Death{team_id: 200} = death]}} = Core.derive(game, timeline)
      assert %{area: :own_base, nx: 800, ny: 800} = Core.classify(death)
    end

    test "allies from the id range when the game has none" do
      game = death_player_game(allies: [], team_id: nil)

      timeline =
        timeline([
          frame(60_000, %{3 => {7100, 7100}, 6 => {7000, 7000}}, [kill(61_000, 6, 1)])
        ])

      assert {:ok, %{deaths: [%Death{team_id: 100, allies_nearby: 1}]}} =
               Core.derive(game, timeline)
    end

    test "skips remakes, missing and broken timelines", %{game: game} do
      assert Core.derive(%{game | remake: true}, timeline([])) == {:skip, :remake}
      assert Core.derive(game, nil) == {:skip, :no_timeline}
      assert Core.derive(game, %{"info" => %{}}) == {:skip, :invalid_timeline}

      assert Core.derive(%{game | puuid: "PUUID-NOBODY"}, timeline([])) ==
               {:skip, :invalid_timeline}

      refute Core.derivable?(%{game | remake: true})
      assert Core.derivable?(game)
    end

    test "a game without deaths", %{game: game} do
      assert {:ok, %GameDeaths{deaths: []}} = Core.derive(game, timeline([frame(0)]))
    end
  end

  defp games(ids, attrs \\ []), do: Enum.map(ids, &death_player_game([match_id: &1] ++ attrs))

  describe "analyze/3" do
    test "too few deaths: no patterns, neutral summary" do
      deaths = %{"G1" => game_deaths("G1", [death("G1", 5), death("G1", 16), death("G1", 30)])}

      analysis = Core.analyze(games(["G1"]), deaths)

      assert %Analysis{games: 1, deaths_total: 3, avg_per_game: 3.0, patterns: []} = analysis
      assert [%{tone: :neutral, text: "Zu wenige Tode" <> _}] = analysis.summary
      assert Enum.map(analysis.by_phase, &{&1.key, &1.count}) == [early: 1, mid: 1, late: 1]
    end

    test "no games at all" do
      analysis = Core.analyze([], %{})

      assert %Analysis{games: 0, deaths_total: 0, avg_per_game: nil, grid: [], points: []} =
               analysis

      assert Enum.all?(analysis.by_phase, &(&1.count == 0 and &1.share == 0.0))
    end

    test "hotspot and alone patterns, summary, distributions" do
      river = for _ <- 1..6, do: death("G1", 16, x: 5000, y: 9800, allies_nearby: 0)

      mid =
        for _ <- 1..4,
            do: death("G2", 5, x: 6000, y: 6000, allies_nearby: 2, traded: true, enemies: 2)

      deaths = %{"G1" => game_deaths("G1", river), "G2" => game_deaths("G2", mid)}
      games = games(["G1", "G2", "G3"]) ++ games(["G4"], remake: true)

      analysis = Core.analyze(games, deaths)

      assert analysis.games == 2
      assert analysis.games_without_timeline == 1
      assert analysis.avg_per_game == 5.0

      assert analysis.patterns == [
               "60 % deiner Tode zwischen Min. 14 und 25 im Fluss, meist ohne Mitspieler in der Nähe.",
               "60 % deiner Tode ohne Mitspieler in der Nähe."
             ]

      assert analysis.summary == [
               %{
                 tone: :negative,
                 text:
                   "60 % deiner Tode zwischen Min. 14 und 25 im Fluss, meist ohne Mitspieler " <>
                     "in der Nähe"
               },
               %{tone: :neutral, text: "Ø 5,0 Tode pro Spiel"}
             ]

      assert [%{key: :river, count: 6, share: 60.0}, %{key: :own_mid, count: 4}] =
               analysis.by_area

      assert [%{key: :alone, count: 6}, %{key: :team, count: 4}] = analysis.by_situation
      assert [%{key: :traded, count: 4}, %{key: :no_trade, count: 6}] = analysis.by_trade
      assert %{col: 3, row: 6, count: 6} in analysis.grid
      assert length(analysis.points) == 10
    end

    test "outnumbered, no trade and enemy jungle patterns (max 3)" do
      deaths =
        for _ <- 1..10, do: death("G1", 20, x: 10_000, y: 7000, enemies: 3, allies_nearby: nil)

      analysis = Core.analyze(games(["G1"]), %{"G1" => game_deaths("G1", deaths)})

      assert [
               "100 % deiner Tode zwischen Min. 14 und 25 im gegnerischen Dschungel.",
               _,
               _
             ] = analysis.patterns

      assert Enum.any?(analysis.patterns, &(&1 =~ "gegen 3 oder mehr Gegner"))
      assert Enum.any?(analysis.patterns, &(&1 =~ "kein Trade"))
    end

    test "spread deaths: no pattern, positive summary" do
      positions = [
        {1000, 8000},
        {8000, 1000},
        {6000, 6200},
        {5000, 9800},
        {4000, 8000},
        {10_000, 7000},
        {5000, 13_500},
        {13_500, 5000},
        {8500, 8300},
        {500, 500}
      ]

      deaths =
        positions
        |> Enum.with_index()
        |> Enum.map(fn {{x, y}, i} ->
          death("G1", 5, x: x, y: y, allies_nearby: 1, traded: rem(i, 2) == 0)
        end)

      analysis = Core.analyze(games(["G1"]), %{"G1" => game_deaths("G1", deaths)})

      assert analysis.patterns == []

      assert analysis.summary == [
               %{tone: :positive, text: "Kein auffälliges Muster"},
               %{tone: :neutral, text: "Ø 10,0 Tode pro Spiel"}
             ]

      assert length(analysis.by_area) == 10
    end

    test "red-side deaths are mirrored for the heatmap" do
      deaths = [death("G1", 5, x: 14_000, y: 14_000, team_id: 200)]
      analysis = Core.analyze(games(["G1"]), %{"G1" => game_deaths("G1", deaths)})

      assert [%{nx: 800, ny: 800, area: :own_base}] = analysis.points
      assert analysis.grid == [%{col: 0, row: 0, count: 1}]
    end
  end

  test "game_view/1 sorts by time" do
    view = Core.game_view(game_deaths("G1", [death("G1", 20), death("G1", 3)]))
    assert Enum.map(view, & &1.minute) == [3, 20]
  end
end
