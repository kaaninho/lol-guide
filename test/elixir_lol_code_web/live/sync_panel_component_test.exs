defmodule ElixirLolCodeWeb.SyncPanelComponentTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  @moduletag :capture_log

  import Phoenix.LiveViewTest
  import ElixirLolCode.SyncTestHelpers

  alias ElixirLolCode.Adapters.MatchStoreMemory
  alias ElixirLolCode.Sync

  @puuid "PUUID-ME"

  setup do
    reset_sync!()
    on_exit(&reset_sync!/0)
    :ok
  end

  # Rendert so lange neu, bis `fun` wahr ist (PubSub-Nachrichten sind asynchron).
  defp eventually(view, fun, tries \\ 50) do
    html = render(view)

    cond do
      fun.(html) ->
        html

      tries == 0 ->
        flunk("condition not met, last render:\n#{html}")

      true ->
        Process.sleep(20)
        eventually(view, fun, tries - 1)
    end
  end

  defp open_profile(conn) do
    {:ok, view, _html} = live(conn, ~p"/summoners/euw1/Faker Fan-EUW")
    render_async(view)
    view
  end

  test "loading a profile tracks the player and shows the synced Solo/Duo games", %{conn: conn} do
    view = open_profile(conn)

    assert has_element?(view, "#sync-panel")
    assert has_element?(view, "#sync-panel-sync-now", "Jetzt synchronisieren")
    assert has_element?(view, "#sync-panel-backfill", "Historie laden (bis 1000)")

    eventually(view, fn html ->
      html =~ ~r/id="sync-panel-stored"[^>]*>2</ and html =~ "Bereit"
    end)

    assert %{game_name: "Faker Fan", platform: "euw1"} =
             MatchStoreMemory.get_tracked_player(@puuid)

    assert MatchStoreMemory.count_player_games(@puuid) == 2
  end

  test "manual sync and backfill update the panel live", %{conn: conn} do
    view = open_profile(conn)
    eventually(view, &(&1 =~ "Bereit" and &1 =~ ~r/id="sync-panel-stored"[^>]*>2</))

    view |> element("#sync-panel-sync-now") |> render_click()
    eventually(view, &(&1 =~ "Fertig – 0 neue Spiele gespeichert."))

    view |> element("#sync-panel-backfill") |> render_click()
    html = eventually(view, &(&1 =~ "Historie vollständig geladen."))
    assert html =~ "sync-panel-progress"
    assert MatchStoreMemory.get_tracked_player(@puuid).backfill_done
  end

  test "auto-sync toggle", %{conn: conn} do
    view = open_profile(conn)
    eventually(view, &(&1 =~ "Bereit"))

    assert has_element?(view, ~s|#sync-panel-auto-sync[aria-checked="false"]|)

    view |> element("#sync-panel-auto-sync") |> render_click()
    assert has_element?(view, ~s|#sync-panel-auto-sync[aria-checked="true"]|)
    assert MatchStoreMemory.get_tracked_player(@puuid).auto_sync

    view |> element("#sync-panel-auto-sync") |> render_click()
    assert has_element?(view, ~s|#sync-panel-auto-sync[aria-checked="false"]|)
    refute MatchStoreMemory.get_tracked_player(@puuid).auto_sync
  end

  test "shows sync errors in German", %{conn: conn} do
    view = open_profile(conn)
    eventually(view, &(&1 =~ "Bereit"))

    send(view.pid, {:sync_status, %{Sync.status(@puuid) | state: :error, error: :forbidden}})
    html = eventually(view, &(&1 =~ "Riot-API-Key"))
    assert html =~ "Fehler"
    assert html =~ "Riot-API-Key ungültig oder abgelaufen."
  end

  test "shows the Riot request budget for the player's region", %{conn: conn} do
    view = open_profile(conn)

    html = eventually(view, &(&1 =~ "sync-panel-budget"))
    assert html =~ "Riot-Anfragen · EUROPE"
    assert html =~ "pro Stunde frei"
    assert html =~ "Gerade frei:"
    assert has_element?(view, "#sync-panel-budget-remaining")

    # Refresh-Nachricht der LiveView wird ohne Fehler verarbeitet
    send(view.pid, :refresh_budget)
    assert has_element?(view, "#sync-panel-budget")
  end
end
