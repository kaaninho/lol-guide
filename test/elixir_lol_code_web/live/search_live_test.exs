defmodule ElixirLolCodeWeb.SearchLiveTest do
  use ElixirLolCodeWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "renders the search form", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/search")
    assert html =~ "Name#TAG"
    assert has_element?(view, ~s(option[value="euw1"][selected]))
  end

  test "submitting navigates to the profile page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/search")

    assert {:error, {:live_redirect, %{to: to}}} =
             view
             |> form("#search-form", %{riot_id: "Faker Fan#EUW", platform: "na1"})
             |> render_submit()

    assert to == "/summoners/na1/Faker%20Fan-EUW"
  end

  test "shows a hint when the # is missing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/search")

    html =
      view
      |> form("#search-form", %{riot_id: "Faker Fan", platform: "euw1"})
      |> render_submit()

    assert html =~ "Bitte eine Riot-ID wie Name#TAG eingeben."
  end
end
