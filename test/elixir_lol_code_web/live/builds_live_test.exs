defmodule ElixirLolCodeWeb.BuildsLiveTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ElixirLolCode.Adapters.{BuildStoreMemory, MatchStoreMemory}
  alias ElixirLolCode.Matches.Core, as: MatchesCore
  alias ElixirLolCode.StaticData

  @path "/summoners/euw1/Faker Fan-EUW/builds"
  @fixtures Path.expand("../../support/fixtures/riot", __DIR__)

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    StaticData.clear_cache()
    on_exit(&StaticData.clear_cache/0)
  end

  defp fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()

  defp store_fixture_match(n) do
    raw = fixture("match_EUW1_700000000#{n}.json")
    timeline = fixture("timeline_EUW1_700000000#{n}.json")
    {:ok, games} = MatchesCore.to_player_games(raw, timeline, "euw1")
    :ok = MatchStoreMemory.store_match(raw["metadata"]["matchId"], raw, timeline, games)
  end

  test "empty state links to the profile page", %{conn: conn} do
    {:ok, view, html} = live(conn, @path)
    assert html =~ "Builds werden aufbereitet"

    html = render_async(view, 2_000)
    assert html =~ "Noch keine Builds"
    assert has_element?(view, ~s|#builds-empty a[href="/summoners/euw1/Faker%20Fan-EUW"]|)
  end

  test "error state for unknown summoner", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Missing-EUW/builds")
    assert render_async(view, 2_000) =~ "Beschwörer nicht gefunden"
  end

  describe "with stored matches" do
    setup do
      store_fixture_match(1)
      store_fixture_match(2)
      :ok
    end

    test "derives the builds and shows the tables with icons", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      html = render_async(view, 2_000)

      assert BuildStoreMemory.derived_match_ids("PUUID-ME") |> MapSet.size() == 2

      assert html =~ "2 Spiele"

      assert has_element?(
               view,
               ~s|#build-filter select[name="champion"] option[selected]|,
               "Ahri"
             )

      assert has_element?(
               view,
               "#item-cores-table",
               "Schattenflamme → Zhonyas Stundenglas → Rabadons Todeshaube"
             )

      assert has_element?(
               view,
               ~s|#item-cores-table img[src="https://ddragon.leagueoflegends.com/cdn/16.24.1/img/item/4645.png"]|
             )

      assert has_element?(view, "#keystones-table", "Elektrokution")

      assert has_element?(
               view,
               ~s|#keystones-table img[src="https://ddragon.leagueoflegends.com/cdn/img/perk-images/Styles/8112.png"]|
             )

      assert has_element?(view, "#summoner-spells-table", "Blitz + Entzünden")

      assert has_element?(
               view,
               ~s|#summoner-spells-table img[src="https://ddragon.leagueoflegends.com/cdn/16.24.1/img/spell/SummonerFlash.png"]|
             )

      assert has_element?(view, "#rune-trees-table", "Herrschaft + Zauberei")
      assert has_element?(view, "#skill-orders-table", "Q > E > W")
      assert has_element?(view, ~s|#keystones-table tr[data-low-sample="true"]|)
    end

    test "filters on a lane opponent", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)

      assert has_element?(view, ~s|select[name="opponent"] option[value="Zed"]|)

      view
      |> element("#build-filter")
      |> render_change(%{"champion" => "Ahri", "opponent" => "Syndra"})

      html = render_async(view, 2_000)
      assert html =~ "1 Spiele"
      assert has_element?(view, ~s|select[name="opponent"] option[selected][value="Syndra"]|)
      assert has_element?(view, "#item-cores-table") == false
      assert html =~ "Noch keine Spiele mit drei fertigen Items."
    end
  end

  test "insights page links to the builds page", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Faker Fan-EUW/insights")
    render_async(view, 2_000)
    assert has_element?(view, ~s|#builds-link[href="/summoners/euw1/Faker%20Fan-EUW/builds"]|)
  end
end
