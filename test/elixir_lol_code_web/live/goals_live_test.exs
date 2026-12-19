defmodule ElixirLolCodeWeb.GoalsLiveTest do
  # Globale Memory-Stores und PubSub → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Adapters.{GoalsStoreMemory, LaneStoreMemory, MatchStoreMemory}
  alias ElixirLolCode.Goals.Goal
  alias ElixirLolCode.Matches.TrackedPlayer

  @puuid "PUUID-ME"
  @path "/summoners/euw1/Faker Fan-EUW/goals"

  setup do
    MatchStoreMemory.reset()
    LaneStoreMemory.reset()
    GoalsStoreMemory.reset()

    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: @puuid,
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1"
      })

    :ok
  end

  defp put_games(deaths) do
    deaths
    |> Enum.with_index()
    |> Enum.map(fn {d, i} ->
      game(
        match_id: "EUW1_#{i}",
        puuid: @puuid,
        deaths: d,
        ended_at: DateTime.add(~U[2026-12-18 20:00:00Z], -i * 3600, :second)
      )
    end)
    |> MatchStoreMemory.put_games()
  end

  defp put_goal(attrs) do
    {:ok, goal} =
      GoalsStoreMemory.create_goal(
        struct!(
          %Goal{puuid: @puuid, kind: :deaths, target: 4, created_at: ~U[2026-12-01 00:00:00Z]},
          attrs
        )
      )

    goal
  end

  test "shows progress per goal: strip, rate, streak", %{conn: conn} do
    # neueste zuerst: 2, 3, 6, 1 Tode → ✓ ✓ ✗ ✓
    put_games([2, 3, 6, 1])
    goal = put_goal(champion_name: "Ahri", role: "MIDDLE")

    {:ok, view, _html} = live(conn, @path)
    html = render_async(view)

    assert html =~ "Tode ≤ 4"
    assert html =~ "Ahri · Mid"
    assert has_element?(view, "#goal-#{goal.id}-strip li", "✓")
    assert has_element?(view, "#goal-#{goal.id}-strip li[data-status=missed]", "✗")
    assert view |> element("#goal-#{goal.id}") |> render() =~ "3/4 · 75 %"
    assert view |> element("#goal-#{goal.id}") |> render() =~ "2 Spiele"
    assert has_element?(view, ~s|#nav-goals[aria-current="page"]|)
  end

  test "create a goal: validation errors, then success", %{conn: conn} do
    put_games([2])
    {:ok, view, _html} = live(conn, @path)
    render_async(view)
    assert has_element?(view, "#goals-empty")

    html =
      view
      |> form("#goal-form", %{"kind" => "cs_per_min", "target" => "viel"})
      |> render_submit()

    assert html =~ "Bitte eine Zahl eingeben."

    view
    |> form("#goal-form", %{"kind" => "deaths", "target" => "3", "retroactive" => "true"})
    |> render_submit()

    html = render_async(view)
    assert html =~ "Tode ≤ 3"
    assert html =~ "angelegt"

    assert [%Goal{kind: :deaths, target: 3.0, retroactive: true}] =
             GoalsStoreMemory.list_goals(@puuid, [])

    # rückwirkend: das Spiel vor dem Anlegen erscheint als Ausgangswert
    assert html =~ "Ausgangswert vor dem Anlegen: 1/1 · 100 %"
  end

  test "edit, archive, restore and delete", %{conn: conn} do
    put_games([2])
    goal = put_goal([])

    {:ok, view, _html} = live(conn, @path)
    render_async(view)

    view |> element("#goal-#{goal.id} button", "Bearbeiten") |> render_click()
    view |> form("#goal-edit-#{goal.id}", %{"target" => "1"}) |> render_submit()
    assert render_async(view) =~ "Tode ≤ 1"

    view |> element("#goal-#{goal.id} button", "Archivieren") |> render_click()
    render_async(view)
    refute has_element?(view, "#goal-#{goal.id}")
    assert has_element?(view, "#archived-goal-#{goal.id}")

    view |> element("#archived-goal-#{goal.id} button", "Wieder aktivieren") |> render_click()
    render_async(view)
    assert has_element?(view, "#goal-#{goal.id}")

    view |> element("#goal-#{goal.id} button", "Archivieren") |> render_click()
    render_async(view)
    view |> element("#archived-goal-#{goal.id} button", "Löschen") |> render_click()
    render_async(view)
    refute has_element?(view, "#archived-goal-#{goal.id}")
    assert GoalsStoreMemory.list_goals(@puuid, []) == []
  end

  test "unknown player", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Niemand-EUW/goals")
    assert render_async(view) =~ "Spieler nicht gespeichert"
  end
end
