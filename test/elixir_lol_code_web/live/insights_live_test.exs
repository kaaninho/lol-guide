defmodule ElixirLolCodeWeb.InsightsLiveTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsUiFixtures

  alias ElixirLolCode.Adapters.MatchStoreMemory

  @path "/summoners/euw1/Faker Fan-EUW/insights"
  @encoded "/summoners/euw1/Faker%20Fan-EUW/insights"

  setup do
    MatchStoreMemory.reset()
    :ok
  end

  test "empty state links to the profile page", %{conn: conn} do
    {:ok, view, html} = live(conn, @path)
    assert html =~ "insights-loading"

    html = render_async(view, 2_000)
    assert html =~ "Noch keine Spiele gespeichert"
    assert has_element?(view, ~s|#insights-empty a[href="/summoners/euw1/Faker%20Fan-EUW"]|)
  end

  test "error state for unknown summoner", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Missing-EUW/insights")
    assert render_async(view, 2_000) =~ "Beschwörer nicht gefunden"
  end

  describe "with stored games" do
    setup do
      MatchStoreMemory.put_games([
        player_game(1),
        player_game(2, win: false),
        player_game(3),
        player_game(4, champion_name: "Syndra", opponent_champion_name: "Akali"),
        player_game(5, champion_name: "Lux", team_position: "UTILITY")
      ])

      :ok
    end

    test "overview tab is the default and shows summary tiles", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      html = render_async(view, 2_000)

      for id <- ~w(insights-filters insights-tabs overview pick-helper summary-tiles) do
        assert has_element?(view, "##{id}"), "missing ##{id}"
      end

      assert has_element?(view, "#tab-overview[aria-current=page]")
      assert has_element?(view, ~s|#summary-matchups[href="#{@encoded}?tab=matchups"]|)
      refute has_element?(view, "#matchups")
      assert html =~ "4S 1N"
      assert has_element?(view, "#pick-form option[value=Zed]")
      assert has_element?(view, "#pick-form option[value=Akali]")
    end

    test "each tab renders its sections, unknown tabs fall back to the overview", %{conn: conn} do
      for {tab, ids} <- [
            {"matchups", ~w(matchups)},
            {"champions", ~w(champion-pool)},
            {"lane", ~w(lane-phase)},
            {"team", ~w(synergies)},
            {"habits", ~w(tilt time-of-day game-length)},
            {"objectives", ~w(objectives)},
            {"patches", ~w(trend)},
            {"nonsense", ~w(overview pick-helper)}
          ] do
        {:ok, view, _html} = live(conn, @path <> "?tab=" <> tab)
        render_async(view, 2_000)

        for id <- ids do
          assert has_element?(view, "##{id}"), "tab #{tab}: missing ##{id}"
        end

        refute has_element?(view, "#overview") and tab != "nonsense"
      end
    end

    test "tab links patch the URL and keep the filters", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?min=1")
      render_async(view, 2_000)

      view |> element("#tab-champions") |> render_click()
      assert_patch(view, @encoded <> "?min=1&tab=champions")
      assert has_element?(view, "#champion-pool-table")
      assert has_element?(view, "#champion-pool-summary")
    end

    test "minimum games hide rows with a hint", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=champions")
      render_async(view, 2_000)

      table = view |> element("#champion-pool-table") |> render()
      assert table =~ "Ahri"
      refute table =~ "Syndra"

      assert view |> element("#champion-pool-table-hidden") |> render() =~
               "2 Zeilen mit weniger Spielen ausgeblendet"

      {:ok, view, _html} = live(conn, @path <> "?tab=champions&min=1")
      render_async(view, 2_000)
      assert view |> element("#champion-pool-table") |> render() =~ "Syndra"
      assert render(view) =~ "wenige Spiele"
      refute has_element?(view, "#champion-pool-table-hidden")
    end

    test "filter form patches the URL and filters before the evaluation", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=matchups")
      render_async(view, 2_000)

      view
      |> element("#insights-filters")
      |> render_change(%{
        "champion" => "Syndra",
        "role" => "",
        "period" => "all",
        "min" => "1",
        "q" => ""
      })

      assert_patch(view, @encoded <> "?champion=Syndra&min=1&tab=matchups")

      table = view |> element("#matchups-table") |> render()
      assert table =~ "Syndra"
      refute table =~ "Ahri"
      assert has_element?(view, "#insights-filters option[value=Syndra][selected]")
    end

    test "role filter and search", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=champions&min=1&role=UTILITY")
      render_async(view, 2_000)
      table = view |> element("#champion-pool-table") |> render()
      assert table =~ "Lux"
      refute table =~ "Ahri"

      {:ok, view, _html} = live(conn, @path <> "?tab=champions&min=1&q=SYN")
      render_async(view, 2_000)
      table = view |> element("#champion-pool-table") |> render()
      assert table =~ "Syndra"
      refute table =~ "Ahri"
    end

    test "filters without matching games show a hint", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?role=TOP")
      render_async(view, 2_000)
      assert has_element?(view, "#insights-no-games")
      assert has_element?(view, "#insights-tabs")
    end

    test "pick helper suggests own champions against the enemy", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)

      view |> element("#pick-form") |> render_change(%{"enemy" => "Zed", "role" => ""})
      render_async(view, 2_000)

      assert view |> element("#pick-suggestions") |> render() =~ "Ahri"
      refute view |> element("#pick-suggestions") |> render() =~ "Syndra"

      view |> element("#pick-form") |> render_change(%{"enemy" => "Zed", "role" => "TOP"})
      render_async(view, 2_000)
      assert has_element?(view, "#pick-empty")
    end
  end

  describe "many champions" do
    setup do
      champions = ~w(Ahri Annie Brand Corki Diana Ekko Fizz Galio Kassadin Lux Syndra Viktor Zoe)

      games =
        champions
        |> Enum.with_index(1)
        |> Enum.map(fn {champion, n} -> player_game(n, champion_name: champion) end)

      old = player_game(99, champion_name: "Garen", patch: "15.1")
      MatchStoreMemory.put_games([old | games])
      :ok
    end

    test "long tables show the top 10 and can be expanded", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=champions&min=1")
      render_async(view, 2_000)

      rows = fn ->
        view
        |> render()
        |> LazyHTML.from_document()
        |> LazyHTML.query("#champion-pool-table tbody tr")
        |> Enum.count()
      end

      assert rows.() == 10
      assert view |> element("#champion-pool-table-toggle") |> render() =~ "+4 weitere anzeigen"

      view |> element("#champion-pool-table-toggle") |> render_click()
      assert rows.() == 14
      assert view |> element("#champion-pool-table-toggle") |> render() =~ "Weniger anzeigen"

      view |> element("#champion-pool-table-toggle") |> render_click()
      assert rows.() == 10
    end

    test "current patch period drops older patches", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=champions&min=1&period=patch")
      render_async(view, 2_000)

      refute view |> element("#champion-pool-table") |> render() =~ "Garen"
      assert has_element?(view, "#insights-filters option[value=patch][selected]")
    end
  end
end
