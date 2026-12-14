defmodule ElixirLolCodeWeb.LaneLiveTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.LaneDetailsFixtures, only: [lane_game: 2]
  import ElixirLolCode.MatchStoreContract, only: [fixture_match: 1]

  alias ElixirLolCode.Adapters.{LaneStoreMemory, MatchStoreMemory}

  @path "/summoners/euw1/Faker Fan-EUW/lane"

  setup do
    MatchStoreMemory.reset()
    LaneStoreMemory.reset()
    :ok
  end

  test "empty state links to the profile page", %{conn: conn} do
    {:ok, view, html} = live(conn, @path)
    assert html =~ "lane-loading"

    html = render_async(view)
    assert html =~ "Noch keine Lane-Daten"
    assert has_element?(view, ~s|#lane-empty a[href="/summoners/euw1/Faker%20Fan-EUW"]|)
    assert has_element?(view, ~s|a[href="/summoners/euw1/Faker%20Fan-EUW/insights"]|)
  end

  test "error state for unknown summoner", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Missing-EUW/lane")
    assert render_async(view) =~ "Beschwörer nicht gefunden"
  end

  test "derives stored timelines while loading", %{conn: conn} do
    {match_id, raw, timeline, games} = fixture_match(1)
    :ok = MatchStoreMemory.store_match(match_id, raw, timeline, games)

    {:ok, view, _html} = live(conn, @path)
    render_async(view)

    assert has_element?(view, "#lane")
    assert has_element?(view, "#lane-chart")
    assert [_] = LaneStoreMemory.lane_games("PUUID-ME")
  end

  describe "with derived lane games" do
    setup do
      # 6× Ahri vs. Zed: Tode um Minute 6–7, hinten im Gold; 1× Syndra vs. Akali.
      ahri =
        for n <- 1..6 do
          lane_game(n,
            gold_diffs: Enum.map(1..15, &(-20 * &1)),
            cs_diffs: Enum.map(1..15, fn _ -> -1 end),
            deaths: [{6, 1}, {7, 2}]
          )
        end

      syndra =
        lane_game(7,
          champion_name: "Syndra",
          opponent_champion_name: "Akali",
          gold_diffs: Enum.map(1..15, &(10 * &1))
        )

      :ok = LaneStoreMemory.store_lane_games("PUUID-ME", [syndra | ahri], [])
      :ok
    end

    test "renders the most played champion with chart, map and tips", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      html = render_async(view)

      assert has_element?(view, ~s|#lane-form select[name=champion] option[value=Ahri][selected]|)
      assert has_element?(view, ~s|#lane-form select[name=opponent] option[value=Zed]|)
      refute has_element?(view, ~s|#lane-form select[name=opponent] option[value=Akali]|)

      for id <- ~w(lane-summary lane-tips lane-curves lane-chart lane-deaths lane-map) do
        assert has_element?(view, "##{id}"), "missing ##{id}"
      end

      assert has_element?(view, "#lane-tip-death_window")
      assert html =~ "zwischen Minute 6 und 8"
      assert has_element?(view, ~s|#lane-map circle[data-gank="true"]|)
      assert has_element?(view, "#lane-metric-gold[aria-pressed=true]")
      assert html =~ "map11.png"
    end

    test "switching the metric redraws the chart", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_async(view)

      view |> element("#lane-metric-cs") |> render_click()

      assert has_element?(view, "#lane-metric-cs[aria-pressed=true]")
      assert view |> element("#lane-chart") |> render() =~ "-1 CS"
    end

    test "selecting another champion resets the opponent", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_async(view)

      view
      |> element("#lane-form")
      |> render_change(%{"champion" => "Ahri", "opponent" => "Zed"})

      assert has_element?(view, ~s|select[name=opponent] option[value=Zed][selected]|)

      view
      |> element("#lane-form")
      |> render_change(%{"champion" => "Syndra", "opponent" => "Zed"})

      assert has_element?(view, ~s|select[name=opponent] option[value=Akali]|)
      refute has_element?(view, ~s|select[name=opponent] option[selected]|)
      assert has_element?(view, "#lane-no-tips")
      assert view |> element("#lane-summary") |> render() =~ "Spiele"
    end
  end
end
