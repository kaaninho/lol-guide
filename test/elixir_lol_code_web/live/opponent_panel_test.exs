defmodule ElixirLolCodeWeb.OpponentPanelTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsUiFixtures

  # Fehlgeschlagene Gegner-Abfragen loggen aus den Async-Tasks.
  @moduletag :capture_log

  alias ElixirLolCode.Adapters.{MatchStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.{Meta, MetaFixtures}

  @path "/summoners/euw1/Faker Fan-EUW/live"

  setup do
    MatchStoreMemory.reset()
    MetaStoreMemory.reset()
    Meta.clear_cache()

    on_exit(fn ->
      MetaStoreMemory.reset()
      Meta.clear_cache()
    end)
  end

  defp render_live(conn) do
    {:ok, view, _html} = live(conn, @path)
    # erst das Spiel, dann der automatisch gestartete Steckbrief des Lane-Gegners
    render_async(view)
    render_async(view)
    view
  end

  # Gespeicherte Spiele, nach denen Zed (PUUID-RANK-BROKEN) der Lane-Gegner ist.
  defp with_lane_opponent do
    MatchStoreMemory.put_games([player_game(1), player_game(2, win: false)])
  end

  test "loads the lane opponent's profile automatically", %{conn: conn} do
    with_lane_opponent()
    view = render_live(conn)

    card = "#opponent-card-PUUID-RANK-BROKEN"
    assert has_element?(view, "#opponent-tab-PUUID-RANK-BROKEN", "Lane")
    assert has_element?(view, card, "Zed")
    assert has_element?(view, card, "Rang nicht verfügbar")
    assert has_element?(view, card, "Stufe 5 · 31k Punkte")
    assert has_element?(view, card, "6 von 6")
    assert has_element?(view, card, "83,3 %")
    assert has_element?(view, card, "5 Siege in Folge")
    assert has_element?(view, card, "Mid")
    assert has_element?(view, "#{card} .opponent-label", "One-Trick")
    assert has_element?(view, "#{card} .opponent-label", "Siegesserie 5")

    assert has_element?(
             view,
             "#opponent-summary",
             "Spielt fast nur Zed (6 der letzten 6 Spiele) – nicht unterschätzen."
           )

    refute has_element?(view, "#opponent-meta")

    # andere Gegner werden nicht automatisch geladen
    refute has_element?(view, "#opponent-card-PUUID-ENEMY-JGL")
    refute has_element?(view, "#opponent-card-PUUID-UNRANKED")
  end

  test "shows the champion's strength in the current patch", %{conn: conn} do
    with_lane_opponent()
    MetaFixtures.fill_summary(999)
    MetaFixtures.ingest_rows([MetaFixtures.champion_stat("Zed", "MIDDLE", 40, 18)])

    view = render_live(conn)

    assert has_element?(view, "#opponent-meta", "Stärke im Patch (Mid)")
    assert has_element?(view, "#opponent-meta", "45,0 % Siege")
    assert has_element?(view, "#opponent-meta", "Pickrate 4,0 %")
    assert has_element?(view, "#opponent-meta", "Meta Silber/Gold · Patch 16.24 · 40 Spiele")
    assert has_element?(view, "#opponent-meta", "wenige Daten")
  end

  test "loads another opponent on click and keeps loaded profiles", %{conn: conn} do
    with_lane_opponent()
    view = render_live(conn)

    html = view |> element("#opponent-tab-PUUID-ENEMY-JGL") |> render_click()
    assert html =~ "opponent-loading"
    render_async(view)

    card = "#opponent-card-PUUID-ENEMY-JGL"
    assert has_element?(view, card, "Wukong")
    assert has_element?(view, card, "nie gespielt")
    assert has_element?(view, card, "Gold II · 67 LP")
    assert has_element?(view, card, "Saison: 54,0 %")
    assert has_element?(view, card, "Jungle")
    refute has_element?(view, "#opponent-card-PUUID-RANK-BROKEN")

    # zurück zum Lane-Gegner: schon geladen, kein erneutes Laden
    html = view |> element("#opponent-tab-PUUID-RANK-BROKEN") |> render_click()
    refute html =~ "opponent-loading"
    assert has_element?(view, "#opponent-card-PUUID-RANK-BROKEN", "Zed")
  end

  test "a failing opponent shows an error without breaking the page", %{conn: conn} do
    view = render_live(conn)

    assert has_element?(view, "#opponent-empty")

    view |> element("#opponent-tab-PUUID-MASTERY-BROKEN") |> render_click()
    render_async(view)

    assert has_element?(view, "#opponent-error", "Steckbrief nicht verfügbar")
    assert has_element?(view, "#opponent-error", "Rate-Limit")
    assert has_element?(view, "#team-100", "Dein Team")
    assert has_element?(view, "#matchups")

    # erneut versuchen → wieder Fehler, andere Gegner funktionieren weiter
    html = view |> element("#opponent-retry") |> render_click()
    assert html =~ "opponent-loading"
    render_async(view)
    assert has_element?(view, "#opponent-error")

    view |> element("#opponent-tab-PUUID-ENEMY-JGL") |> render_click()
    render_async(view)
    assert has_element?(view, "#opponent-card-PUUID-ENEMY-JGL")
  end
end
