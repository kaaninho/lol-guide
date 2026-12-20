defmodule ElixirLolCode.PickHelper.CardTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.Deaths.{Death, GameDeaths}
  alias ElixirLolCode.Meta.{BuildRow, BuildsView, MatchupView, Source}
  alias ElixirLolCode.Notes.Note
  alias ElixirLolCode.PickHelper.{Card, MatchupCard}

  @items Map.new(
           [1001, 2002, 3003, 4004, 5005, 6006],
           &{&1, %{name: "Item #{&1}", finished: true}}
         )

  defp source(games, low? \\ false),
    do: %Source{
      patches: ["16.24"],
      tiers: ~w(SILVER GOLD),
      games: games,
      min_games: 30,
      low_sample?: low?
    }

  defp meta_view(champion, games, wins) do
    %MatchupView{
      champion: champion,
      role: "MIDDLE",
      opponent: "Veigar",
      source: source(games),
      games: games,
      wins: wins,
      win_rate: Float.round(wins / games * 100, 1),
      gold: %{at_10: 80.0, at_15: 152.4},
      cs: %{at_10: 2.36, at_15: 4.0},
      timeline_games: %{at_10: 300, at_15: 280}
    }
  end

  defp matchup_games do
    for {win, i} <- Enum.with_index([true, true, false, true, true, false]) do
      game(
        match_id: "M#{i}",
        champion_name: "Ahri",
        opponent_champion_name: "Veigar",
        win: win,
        started_at: DateTime.add(~U[2026-01-05 20:00:00Z], i, :day),
        gold_diff_at_15: 300,
        cs_diff_at_10: 5
      )
    end
  end

  defp build_for(game, items, opponent \\ "Veigar") do
    %PlayerBuild{
      match_id: game.match_id,
      puuid: "me",
      champion_name: "Ahri",
      opponent_champion_name: opponent,
      team_position: "MIDDLE",
      win: game.win,
      item_purchases: items
    }
  end

  defp input(overrides) do
    Map.merge(
      %{
        kind: :pick,
        champion: "Ahri",
        opponent: "Veigar",
        role: "MIDDLE",
        games: matchup_games(),
        meta_matchup: meta_view("Ahri", 380, 205),
        notes: [],
        builds: [],
        items: @items,
        meta_builds: nil,
        game_deaths: %{},
        names: %{}
      },
      Map.new(overrides)
    )
  end

  test "reasons, lane values (own and meta) and the last 5 games, newest first" do
    card = Card.build(input([]))

    assert %MatchupCard{kind: :pick, champion: "Ahri", opponent: "Veigar", role: "MIDDLE"} = card
    assert Enum.any?(card.reasons, &(&1 =~ "Deine Bilanz gegen Veigar: 4/2"))
    assert Enum.any?(card.reasons, &(&1 =~ "In der Lane-Phase stark: Ø +300 Gold @15"))

    assert card.lane.own == %{gold_15: 300, gold_15_games: 6, cs_10: 5.0, cs_10_games: 6}
    assert card.lane.meta == %{gold_15: 152, gold_15_games: 280, cs_10: 2.4, cs_10_games: 300}

    assert Enum.map(card.recent, & &1.match_id) == ~w(M5 M4 M3 M2 M1)
    assert %{win: false, kills: 5, deaths: 2, assists: 5, gold_diff_at_15: 300} = hd(card.recent)
  end

  test "counter card uses the counter reason" do
    card =
      Card.build(
        input(
          kind: :counter,
          champion: "Kassadin",
          games: matchup_games(),
          meta_matchup: meta_view("Kassadin", 412, 231)
        )
      )

    assert [text] = card.reasons

    assert text =~
             "Meta-Konter: 56 % aus 412 Spielen gegen Veigar – du hast ihn noch nie gespielt"

    assert card.recent == []
    assert card.lane.own.gold_15 == nil
  end

  test "without any data: honest reason, no build, no lane, no games" do
    card = Card.build(input(games: [], meta_matchup: nil))

    assert card.reasons == [
             "Keine Daten zum Duell gegen Veigar – Rang nur aus deiner Stärke mit Ahri."
           ]

    assert card.build == nil
    assert card.lane.meta == nil
    assert card.recent == []
    assert card.deaths == %{pattern: nil, deaths: 0, games: 0}
  end

  test "notes are passed through" do
    note = %Note{puuid: "me", champion: "Ahri", opponent: "Veigar", text: "Cage ausweichen"}
    assert [%Note{text: "Cage ausweichen"}] = Card.build(input(notes: [note])).notes
  end

  describe "core build" do
    test "own proven core against the opponent wins" do
      games = matchup_games()
      builds = Enum.map(games, &build_for(&1, [1001, 2002, 3003]))

      assert %{items: [1001, 2002, 3003], source: :own_matchup, games: 6} =
               Card.build(input(builds: builds)).build
    end

    test "carries German item names for tooltips (unknown ids as „Item <ID>“)" do
      builds = Enum.map(matchup_games(), &build_for(&1, [1001, 2002, 3003]))

      items =
        @items
        |> Map.put(1001, %{name: "Zauberschuhe", finished: true})
        |> Map.put(2002, %{name: "Ludens Begleiter", finished: true})
        |> Map.put(3003, %{finished: true})

      assert %{item_names: ["Zauberschuhe", "Ludens Begleiter", "Item 3003"]} =
               Card.build(input(builds: builds, items: items)).build
    end

    test "falls back to the own core in the role, then to the meta core" do
      others =
        for i <- 1..3,
            do: game(match_id: "X#{i}", champion_name: "Ahri", opponent_champion_name: "Zed")

      builds = Enum.map(others, &build_for(&1, [4004, 5005, 6006], "Zed"))

      assert %{items: [4004, 5005, 6006], source: :own, games: 3} =
               Card.build(input(games: matchup_games() ++ others, builds: builds)).build

      view = %BuildsView{
        champion: "Ahri",
        role: "MIDDLE",
        source: source(500),
        opponent: "Veigar",
        opponent_source: source(40),
        rows: %{
          core: [
            %BuildRow{
              kind: :core,
              key: [1001, 4004, 6006],
              games: 200,
              win_rate: 52.0,
              low_sample: false
            }
          ]
        },
        vs_opponent: %{
          core: [
            %BuildRow{
              kind: :core,
              key: [2002, 3003, 5005],
              games: 40,
              win_rate: 55.0,
              low_sample: false
            }
          ]
        }
      }

      assert %{items: [2002, 3003, 5005], source: :meta_matchup} =
               Card.build(input(meta_builds: view)).build

      thin = %{view | opponent_source: source(5, true)}

      assert %{items: [1001, 4004, 6006], source: :meta} =
               Card.build(input(meta_builds: thin)).build
    end
  end

  describe "death pattern" do
    test "from 10 deaths against the opponent on" do
      games = matchup_games()

      game_deaths =
        Map.new(games, fn game ->
          deaths =
            for s <- [0, 1],
                do: %Death{
                  match_id: game.match_id,
                  at_ms: (15 * 60 + s) * 1000,
                  x: 7400,
                  y: 7300,
                  team_id: 100,
                  allies_nearby: 0,
                  enemies: 1
                }

          {game.match_id, %GameDeaths{match_id: game.match_id, puuid: "me", deaths: deaths}}
        end)

      card = Card.build(input(game_deaths: game_deaths))
      assert %{deaths: 12, games: 6, pattern: pattern} = card.deaths
      assert pattern =~ "deiner Tode zwischen Min. 14 und 25"

      few = Map.take(game_deaths, ["M0", "M1"])
      assert %{deaths: 4, games: 2, pattern: nil} = Card.build(input(game_deaths: few)).deaths
    end
  end
end
