defmodule ElixirLolCodeWeb.NavBarTest do
  # Der Standardspieler kommt aus dem globalen MatchStoreMemory → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ElixirLolCode.Adapters.MatchStoreMemory
  alias ElixirLolCode.Matches.TrackedPlayer

  @player_links ~w(nav-live nav-games nav-insights nav-goals nav-lane nav-builds nav-notes)

  setup do
    MatchStoreMemory.reset()
    :ok
  end

  defp track_default_player do
    MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
      puuid: "P-ME",
      game_name: "Kaaninho",
      tag_line: "EUW",
      platform: "euw1",
      auto_sync: true
    })
  end

  test "without tracked players the player links are hidden", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/search")

    assert has_element?(view, ~s|#nav-bar #nav-overview[href="/"]|, "Übersicht")
    assert has_element?(view, ~s|#nav-bar #nav-meta[href="/meta"]|, "Meta")
    assert has_element?(view, "#nav-search-form")
    refute has_element?(view, "#nav-player")
    for id <- @player_links, do: refute(has_element?(view, "#" <> id))
  end

  test "outside summoner pages the player links point to the default player", %{conn: conn} do
    track_default_player()
    {:ok, view, _html} = live(conn, ~p"/meta")

    assert has_element?(view, "#nav-player", "Kaaninho#EUW")

    for {id, suffix} <- [
          {"nav-live", "/live"},
          {"nav-games", ""},
          {"nav-insights", "/insights"},
          {"nav-goals", "/goals"},
          {"nav-lane", "/lane"},
          {"nav-builds", "/builds"},
          {"nav-notes", "/notes"}
        ] do
      assert has_element?(view, ~s|##{id}[href="/summoners/euw1/Kaaninho-EUW#{suffix}"]|)
    end

    assert has_element?(view, ~s|#nav-meta[aria-current="page"]|)
    refute has_element?(view, ~s|#nav-games[aria-current]|)
    assert has_element?(view, ~s|#nav-platform option[value="euw1"][selected]|)
  end

  test "on a summoner page the player links point to the viewed player", %{conn: conn} do
    track_default_player()
    {:ok, view, _html} = live(conn, "/summoners/na1/Faker Fan-EUW/insights")

    assert has_element?(view, "#nav-player", "Faker Fan#EUW")

    assert has_element?(
             view,
             ~s|#nav-insights[aria-current="page"][href="/summoners/na1/Faker%20Fan-EUW/insights"]|
           )

    assert has_element?(view, ~s|#nav-games[href="/summoners/na1/Faker%20Fan-EUW"]|)
    refute has_element?(view, ~s|#nav-games[aria-current]|)
    refute has_element?(view, ~s|#nav-meta[aria-current]|)
    assert has_element?(view, ~s|#nav-platform option[value="na1"][selected]|)
  end

  test "the active link follows the page", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Faker Fan-EUW/builds")
    assert has_element?(view, ~s|#nav-builds[aria-current="page"]|)
    refute has_element?(view, ~s|#nav-insights[aria-current]|)
  end

  test "the search field navigates to the profile", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/meta")

    assert {:error, {:live_redirect, %{to: "/summoners/na1/Faker%20Fan-EUW"}}} =
             view
             |> form("#nav-search-form", %{riot_id: "Faker Fan#EUW", platform: "na1"})
             |> render_submit()
  end

  test "the search field shows a hint for an invalid riot id", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/meta")

    html =
      view
      |> form("#nav-search-form", %{riot_id: "Faker Fan", platform: "euw1"})
      |> render_submit()

    assert html =~ "Bitte eine Riot-ID wie Name#TAG eingeben."
  end
end
