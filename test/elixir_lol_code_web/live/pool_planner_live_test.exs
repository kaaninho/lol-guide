defmodule ElixirLolCodeWeb.PoolPlannerLiveTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsUiFixtures
  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.{MatchStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.Meta

  @path "/summoners/euw1/Faker Fan-EUW/insights"

  setup do
    MatchStoreMemory.reset()
    MetaStoreMemory.reset()
    Meta.clear_cache()
    on_exit(&Meta.clear_cache/0)

    # Mid-Pool: Ahri (gut gegen Zed), Syndra (schwach gegen Akali); Lux nur Support.
    MatchStoreMemory.put_games(
      for(n <- 1..4, do: player_game(n, win: n != 4)) ++
        for(
          n <- 5..7,
          do:
            player_game(n,
              champion_name: "Syndra",
              opponent_champion_name: "Akali",
              win: n == 5
            )
        ) ++
        [player_game(8, champion_name: "Lux", team_position: "UTILITY")]
    )

    fill_summary(20)

    ingest_rows([
      champion_stat("Zed", "MIDDLE", 6, 3),
      champion_stat("Akali", "MIDDLE", 4, 2),
      matchup_stat("Ahri", "MIDDLE", "Zed", 380, 198),
      matchup_stat("Syndra", "MIDDLE", "Akali", 300, 135),
      matchup_stat("Galio", "MIDDLE", "Akali", 300, 165),
      matchup_stat("Galio", "MIDDLE", "Zed", 300, 162)
    ])

    :ok
  end

  # Der Plan startet erst, wenn die Spiele geladen sind – also nach dem ersten Async-Lauf.
  defp await_plan(view, tries \\ 20) do
    html = render_async(view, 2_000)

    if tries > 0 and
         (html =~ "pool-loading" or html =~ "Pool-Planer wird berechnet" or
            html =~ "insights-loading") do
      Process.sleep(20)
      await_plan(view, tries - 1)
    else
      html
    end
  end

  test "pool tab: combo cards, gaps, learn suggestion, matrix and thin-data hint", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path <> "?tab=pool")
    await_plan(view)

    assert has_element?(view, "#tab-pool[aria-current=page]")
    assert has_element?(view, "#pool-planner[data-role=MIDDLE]")
    assert render(view) =~ "deine Hauptrolle"

    duo = view |> element("#pool-combos-2-1") |> render()
    assert duo =~ ~s|data-champions="Ahri,Syndra"|
    assert has_element?(view, "#pool-combos-2-1 img[data-gap=Akali]")

    assert view |> element("#pool-learn li[data-champion=Galio]") |> render() =~
             "Lerne Galio: schließt Lücken gegen Akali"

    assert has_element?(view, "#new-combos-2-1[data-coverage=\"100.0\"]")

    assert has_element?(view, "#pool-matrix tr[data-champion=Ahri][data-kind=pool]")
    assert has_element?(view, "#pool-matrix tr[data-champion=Galio][data-kind=new]")
    assert has_element?(view, "#pool-matrix th[data-opponent=Zed]")

    assert view |> element("#pool-hints") |> render() =~ "Wenig Meta-Daten für die Rolle"
  end

  test "overview tile summarises the best combination and links to the pool tab", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path)
    await_plan(view)

    tile = view |> element("#summary-pool") |> render()
    assert tile =~ "Bestes Duo: Ahri, Syndra"
    assert tile =~ "Lerne Galio"
    assert has_element?(view, "#summary-pool .text-rose-300", "Lücken: Akali")
    assert has_element?(view, ~s|#summary-pool[href$="tab=pool"]|)
  end

  test "role comes from the global filter", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path <> "?tab=pool&role=UTILITY")
    await_plan(view)

    assert has_element?(view, "#pool-planner[data-role=UTILITY]")
    assert render(view) =~ "Rolle aus dem Filter"
    assert view |> element("#pool-only") |> render() =~ "Noch kein Champion"
  end
end
