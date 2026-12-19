defmodule ElixirLolCodeWeb.MatchupCardComponentTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsUiFixtures, only: [player_game: 2]
  import ExUnit.CaptureLog

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    LaneStoreMemory,
    MatchStoreMemory,
    MetaStoreMemory
  }

  alias ElixirLolCode.{Meta, MetaFixtures}
  alias ElixirLolCode.Matches.Core, as: MatchesCore
  alias ElixirLolCode.StaticData

  @path "/summoners/euw1/Faker Fan-EUW/live"
  @fixtures Path.expand("../../support/fixtures/riot", __DIR__)

  setup do
    MatchStoreMemory.reset()
    LaneStoreMemory.reset()
    BuildStoreMemory.reset()
    StaticData.clear_cache()
    MetaStoreMemory.reset()
    Meta.clear_cache()

    on_exit(fn ->
      StaticData.clear_cache()
      MetaStoreMemory.reset()
      Meta.clear_cache()
    end)
  end

  defp fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()

  # Match 1: Ahri vs. Zed, Match 2: Ahri vs. Syndra (beide mit Timeline).
  defp store_fixture_match(n) do
    raw = fixture("match_EUW1_700000000#{n}.json")
    timeline = fixture("timeline_EUW1_700000000#{n}.json")
    {:ok, games} = MatchesCore.to_player_games(raw, timeline, "euw1")
    :ok = MatchStoreMemory.store_match(raw["metadata"]["matchId"], raw, timeline, games)
  end

  defp render_live(conn) do
    {:ok, view, _html} = live(conn, @path)
    # 1. Runde: Live-Spiel, 2. Runde: Matchup-Karte (startet erst mit dem Spiel).
    with_log(fn ->
      render_async(view, 2_000)
      render_async(view, 2_000)
    end)

    view
  end

  test "shows the matchup against the likely lane opponent", %{conn: conn} do
    store_fixture_match(1)
    store_fixture_match(2)

    view = render_live(conn)

    assert has_element?(view, "#matchup-card", "Dein Matchup:")
    assert has_element?(view, "#matchup-card h2", "Ahri")
    assert has_element?(view, "#matchup-card h2", "Zed")
    assert has_element?(view, ~s|#matchup-opponent-Zed[aria-pressed="true"]|)
    assert has_element?(view, ~s|#matchup-opponent-Chogath[aria-pressed="false"]|)

    assert has_element?(view, "#matchup-small-sample", "Nur 1 Spiel in diesem Matchup")
    assert has_element?(view, "#matchup-record", "Ahri vs. Zed")
    assert has_element?(view, "#matchup-record", "(1 Spiel)")
    assert has_element?(view, "#matchup-champion-record", "(2 Spiele)")
    assert has_element?(view, "#matchup-opponent-record", "Gegen Zed (alle Champions)")
    assert has_element?(view, "#matchup-lane-gold")
    assert has_element?(view, "#matchup-deaths", "Ø Tode vor 15:00")
    assert has_element?(view, "#matchup-keystones", "Elektrokution")

    assert has_element?(
             view,
             ~s|#matchup-keystones img[src="https://ddragon.leagueoflegends.com/cdn/img/perk-images/Styles/8112.png"]|
           )

    assert has_element?(view, "#matchup-spells", "Blitz + Entzünden")
  end

  test "shows meta values next to the own ones", %{conn: conn} do
    store_fixture_match(1)
    store_fixture_match(2)
    MetaFixtures.fill_summary(3)

    MetaFixtures.ingest_rows([
      MetaFixtures.matchup_stat("Ahri", "MIDDLE", "Zed", 1234, 691,
        timeline_games_10: 1200,
        gold_diff_10: 180_000
      )
    ])

    view = render_live(conn)

    assert has_element?(
             view,
             "#matchup-meta-source",
             "Meta Silber/Gold · Patch 16.24 · 1.234 Spiele"
           )

    assert has_element?(view, "#matchup-meta-win-rate", "Meta: 56,0 %")
    assert has_element?(view, "#matchup-meta-win-rate", "du: 100,0 %")
    assert has_element?(view, "#matchup-meta-gold-at_10", "Meta: +150")
    assert has_element?(view, "#matchup-meta-tip", "gutes Matchup")
    refute has_element?(view, "#matchup-meta-cs-at_15")
  end

  test "shows no meta block without meta data", %{conn: conn} do
    store_fixture_match(1)

    view = render_live(conn)

    assert has_element?(view, "#matchup-record")
    refute has_element?(view, "#matchup-meta")
  end

  test "lets the player pick the opponent when no lane opponent is known", %{conn: conn} do
    MatchStoreMemory.put_games([
      player_game(1, opponent_champion_name: "Garen"),
      player_game(2, opponent_champion_name: "Garen", win: false)
    ])

    view = render_live(conn)

    assert has_element?(view, "#matchup-pick-opponent", "Kein Lane-Gegner bestimmt")
    refute has_element?(view, "#matchup-body")
    refute has_element?(view, ~s|#matchup-opponents button[aria-pressed="true"]|)

    view |> element("#matchup-opponent-Lux") |> render_click()
    with_log(fn -> render_async(view, 2_000) end)

    assert has_element?(view, ~s|#matchup-opponent-Lux[aria-pressed="true"]|)
    assert has_element?(view, "#matchup-card h2", "Lux")
    refute has_element?(view, "#matchup-pick-opponent")
    assert has_element?(view, "#matchup-empty", "Dieses Matchup hast du noch nie gespielt.")
    assert has_element?(view, "#matchup-empty", "mit Ahri gegen alle Gegner")
    assert has_element?(view, "#matchup-record", "keine Spiele")
    assert has_element?(view, "#matchup-champion-record", "1S 1N")
    assert has_element?(view, "#matchup-body", "Ahri gegen alle Gegner")
  end

  test "switching the opponent recomputes the card", %{conn: conn} do
    store_fixture_match(1)

    view = render_live(conn)
    assert has_element?(view, "#matchup-record", "1S 0N")

    view |> element("#matchup-opponent-MonkeyKing") |> render_click()
    with_log(fn -> render_async(view, 2_000) end)

    assert has_element?(view, "#matchup-card h2", "Wukong")
    assert has_element?(view, "#matchup-empty")
    assert has_element?(view, "#matchup-champion-record", "1S 0N")
  end

  test "empty history shows the empty state without aggregates", %{conn: conn} do
    MatchStoreMemory.put_games([
      player_game(1, champion_name: "Lux", opponent_champion_name: "Zed")
    ])

    view = render_live(conn)

    # Lux-Spiel gegen Zed zählt nicht für Ahri → keine Markierung, Auswahl nötig.
    view |> element("#matchup-opponent-Zed") |> render_click()
    with_log(fn -> render_async(view, 2_000) end)

    assert has_element?(view, "#matchup-empty", "noch nie gespielt")
    assert has_element?(view, "#matchup-no-data", "noch keine gespeicherten Solo/Duo-Spiele")
    assert has_element?(view, "#matchup-opponent-record", "1S 0N")
    refute has_element?(view, "#matchup-lane")
  end
end
