defmodule ElixirLolCodeWeb.LiveGameLiveTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsUiFixtures
  import ExUnit.CaptureLog

  alias ElixirLolCode.Adapters.MatchStoreMemory

  @path "/summoners/euw1/Faker Fan-EUW/live"

  setup do
    MatchStoreMemory.reset()
    :ok
  end

  defp render_live(conn, path) do
    {:ok, view, html} = live(conn, path)
    {view, html, with_log(fn -> render_async(view) end) |> elem(0)}
  end

  test "shows both teams with ranks, masteries and spells", %{conn: conn} do
    {view, html, rendered} = render_live(conn, @path)

    assert html =~ "live-game-loading"
    assert rendered =~ "Ranked Solo/Duo"
    assert has_element?(view, "#team-100", "Dein Team")
    assert has_element?(view, "#team-200", "Gegner")
    assert has_element?(view, "#live-game-duration")

    # eigener Spieler: Champion, Riot-ID, Rang, Zauber, Masteries
    assert has_element?(view, "#player-PUUID-ME", "Ahri")
    assert has_element?(view, "#player-PUUID-ME", "Gold II · 67 LP")
    assert has_element?(view, "#player-PUUID-ME", "54,0 %")
    assert has_element?(view, ~s|#player-PUUID-ME img[alt="Blitz"]|)

    assert view
           |> element("#player-PUUID-ME")
           |> render()
           |> String.split("class=\"mastery\"")
           |> length() == 4

    assert has_element?(view, ~s|#player-PUUID-ALLY-TOP a[href="/summoners/euw1/Top%20Mate-EUW"]|)

    # unbekannter Champion-Key und Teilergebnisse
    assert has_element?(view, "#player-PUUID-ENEMY-BOT", "Champion 950")
    assert has_element?(view, "#player-PUUID-UNRANKED", "Ungerankt")
    assert has_element?(view, "#player-PUUID-RANK-BROKEN .rank-unavailable")
    assert has_element?(view, "#player-PUUID-MASTERY-BROKEN .mastery-unavailable")
    assert has_element?(view, "#player-PUUID-MASTERY-BROKEN", "Gold II")
  end

  test "shows the own record against each enemy and marks the lane opponent", %{conn: conn} do
    MatchStoreMemory.put_games([
      player_game(1),
      player_game(2, win: false, gold_diff_at_15: -100),
      player_game(3, champion_name: "Lux", opponent_champion_name: "Lux")
    ])

    {view, _html, _rendered} = render_live(conn, @path)

    assert has_element?(view, "#matchups", "Mit Ahri")
    assert has_element?(view, "#matchup-PUUID-RANK-BROKEN", "1S 1N")
    assert has_element?(view, "#matchup-PUUID-RANK-BROKEN", "Ø Gold @15 +100")
    assert has_element?(view, "#matchup-PUUID-RANK-BROKEN .lane-opponent")
    assert has_element?(view, "#matchup-PUUID-UNRANKED", "1S 0N")
    refute has_element?(view, "#matchup-PUUID-UNRANKED .lane-opponent")
    assert has_element?(view, "#matchup-PUUID-ENEMY-JGL", "keine Spiele")
  end

  test "not in game state and refresh", %{conn: conn} do
    {view, _html, rendered} = render_live(conn, "/summoners/euw1/Offline-EUW/live")

    assert rendered =~ "Nicht im Spiel"
    assert has_element?(view, "#live-game-error")

    html = view |> element("#refresh-live-game") |> render_click()
    assert html =~ "live-game-loading"
    assert render_async(view) =~ "Nicht im Spiel"
  end

  test "rate limit and unknown summoner errors", %{conn: conn} do
    {_view, _html, rendered} = render_live(conn, "/summoners/euw1/LiveLimited-EUW/live")
    assert rendered =~ "Zu viele Anfragen"

    {_view, _html, rendered} = render_live(conn, "/summoners/euw1/Missing-EUW/live")
    assert rendered =~ "Beschwörer nicht gefunden"
  end

  test "the profile header links to the live game", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Faker Fan-EUW")
    with_log(fn -> render_async(view) end)

    assert has_element?(
             view,
             ~s|#live-game-link[href="/summoners/euw1/Faker%20Fan-EUW/live"]|,
             "Live-Spiel"
           )
  end
end
