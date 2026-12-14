defmodule ElixirLolCodeWeb.InsightsLiveTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsUiFixtures

  alias ElixirLolCode.Adapters.MatchStoreMemory

  @path "/summoners/euw1/Faker Fan-EUW/insights"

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

  test "header links to the lane phase page", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path)

    assert has_element?(
             view,
             ~s|#insights-lane-link[href="/summoners/euw1/Faker%20Fan-EUW/lane"]|,
             "Lane-Phase"
           )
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

    test "renders all sections", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      html = render_async(view, 2_000)

      for id <-
            ~w(overview pick-helper matchups champion-pool lane-phase synergies game-length time-of-day tilt objectives trend) do
        assert has_element?(view, "##{id}"), "missing section ##{id}"
      end

      assert html =~ "4S 1N"
      assert html =~ "wenige Spiele"
      assert has_element?(view, "#pick-form option[value=Zed]")
      assert has_element?(view, "#pick-form option[value=Akali]")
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

    test "matchups can be filtered by own champion", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)

      html =
        view |> element("#matchup-filter") |> render_change(%{"champion" => "Syndra"})

      table = view |> element("#matchups-table") |> render()
      assert table =~ "Syndra"
      refute table =~ "Ahri"
      assert html =~ "Syndra"
    end
  end

  test "profile page links to the insights page", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Faker Fan-EUW")
    render_async(view, 2_000)
    assert has_element?(view, ~s|#insights-link[href="/summoners/euw1/Faker%20Fan-EUW/insights"]|)
  end
end
