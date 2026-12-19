defmodule ElixirLolCodeWeb.LiveCompanionLiveTest do
  # Globale Fakes (LiveClient, Memory-Stores, Caches) → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    LaneStoreMemory,
    LiveClientFake,
    MatchStoreMemory,
    MetaStoreMemory
  }

  alias ElixirLolCode.{Meta, MetaFixtures, StaticData}

  @live_path "/summoners/euw1/Faker Fan-EUW/live"

  setup do
    MatchStoreMemory.reset()
    LaneStoreMemory.reset()
    BuildStoreMemory.reset()
    LiveClientFake.reset()
    StaticData.clear_cache()
    MetaStoreMemory.reset()
    Meta.clear_cache()

    on_exit(fn ->
      LiveClientFake.reset()
      StaticData.clear_cache()
      MetaStoreMemory.reset()
      Meta.clear_cache()
    end)
  end

  defp store_meta do
    MetaFixtures.fill_summary(2)

    MetaFixtures.ingest_rows([
      MetaFixtures.matchup_stat("Ahri", "MIDDLE", "Zed", 200, 90,
        timeline_games_10: 200,
        timeline_games_15: 200,
        gold_diff_10: 200 * 150,
        gold_diff_15: 200 * 400
      ),
      MetaFixtures.build_stat("Ahri", "MIDDLE", :keystone, "8112", 400, 210),
      MetaFixtures.build_stat("Ahri", "MIDDLE", :core, "6655-4645-3089", 300, 160)
    ])
  end

  # Einen Poll auslösen und alle daraus folgenden asynchronen Schritte abwarten.
  defp poll(view) do
    send(view.pid, :item_advice_poll)

    with_log(fn ->
      render_async(view, 2_000)
      render_async(view, 2_000)
    end)

    view
  end

  describe "live page" do
    test "shows the item comparison, and the cheat sheet", %{conn: conn} do
      store_meta()
      {:ok, view, _html} = live(conn, @live_path)
      with_log(fn -> render_async(view, 2_000) end)
      poll(view)

      assert has_element?(view, "#item-comparison-verdict", "Item-Vorteil")
      assert has_element?(view, "#item-comparison-verdict", "guter Moment für Trades")

      assert has_element?(
               view,
               "#item-comparison-summary",
               "Du: 2 fertige Items (8.250 g) · Gegner: 0 (0 g)"
             )

      assert has_element?(view, "#item-comparison-level", "Level-Vorteil (13 vs. 12)")

      assert has_element?(view, "#cheat-sheet", "Zed")
      assert has_element?(view, "#cheat-sheet-meta", "45,0 %")
      assert has_element?(view, "#cheat-sheet-meta", "früh Druck machen, späte Phase meiden")
      assert has_element?(view, "#cheat-sheet-own", "Noch keine eigenen Spiele")
      assert has_element?(view, "#cheat-sheet-build", "Elektrokution")
      assert has_element?(view, "#cheat-sheet-build", "allgemein")
    end

    test "without the live client the cards wait", %{conn: conn} do
      LiveClientFake.put_response({:error, :not_in_game})
      {:ok, view, _html} = live(conn, @live_path)
      with_log(fn -> render_async(view, 2_000) end)
      poll(view)

      assert has_element?(view, "#item-comparison-waiting")
      assert has_element?(view, "#cheat-sheet-waiting")
    end
  end
end
