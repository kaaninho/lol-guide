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
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.Matches.TrackedPlayer

  @live_path "/summoners/euw1/Faker Fan-EUW/live"
  @screen_path "/summoners/euw1/Faker Fan-EUW/live/screen"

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

  defp store_builds do
    builds =
      for n <- 1..3 do
        %PlayerBuild{
          match_id: "EUW1_#{n}",
          puuid: "PUUID-ME",
          champion_name: "Ahri",
          win: true,
          patch: "16.24",
          item_purchases: [6655, 4645, 3089]
        }
      end

    :ok = BuildStoreMemory.store_builds(builds)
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

  defp track_me do
    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: "PUUID-ME",
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1"
      })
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
    test "shows the item comparison, the cheat sheet and the second screen link", %{conn: conn} do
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

      assert has_element?(
               view,
               ~s|#screen-link a[href$="/live/screen"]|,
               "Zweitbildschirm öffnen"
             )

      assert has_element?(view, "#screen-url", "/live/screen")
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

  describe "second screen" do
    test "in game: stats, buy now with plan, comparison and cheat sheet, no nav",
         %{conn: conn} do
      track_me()
      store_builds()
      store_meta()

      {:ok, view, _html} = live(conn, @screen_path)
      poll(view)

      refute has_element?(view, "#nav-bar")
      assert has_element?(view, ~s|#live-screen[phx-hook="WakeLock"]|)
      assert has_element?(view, "#screen-in-game")
      assert has_element?(view, "#screen-stats", "25:34")
      assert has_element?(view, "#screen-stats", "13")
      assert has_element?(view, "#screen-stats", "7/2/5")
      assert has_element?(view, "#screen-next-item", "Rabadons Todeshaube")
      assert has_element?(view, "#screen-buy-now", "Kauf jetzt")
      assert has_element?(view, ~s|#screen-next-item img[src$="/img/item/3089.png"]|)
      assert has_element?(view, ~s|#screen-next-item [data-tier-badge]|)

      assert has_element?(
               view,
               "#screen-buy-now-reason",
               "Rabadons Todeshaube (Meta-Standard, 53 % in 300 Spielen) – danach Morellonomicon"
             )

      assert has_element?(
               view,
               "#screen-buy-now-purchase",
               "Du hast 1.300 Gold – kauf jetzt Explosionszauberstab für 850 Gold."
             )

      assert has_element?(view, "#screen-buy-now-plan-3089")
      assert has_element?(view, ~s|#screen-buy-now-plan-3165 img[src$="/img/item/3165.png"]|)
      assert has_element?(view, ~s|#screen-situational-list li [data-tier-badge]|)
      assert has_element?(view, ~s|#screen-situational-list-3165 img[src$="/img/item/3165.png"]|)
      assert has_element?(view, "#screen-situational", "Weitere Antworten auf das Gegnerteam")
      assert has_element?(view, "#screen-situational-list-3165", "Schwere Wunden gegen")
      assert has_element?(view, "#screen-situational-list li", "Zhonyas Stundenglas")
      assert view |> element("#screen-situational-list") |> render() |> count_li() <= 2
      assert has_element?(view, "#screen-comparison", "Item-Vorteil")
      assert has_element?(view, "#screen-comparison", "Level-Vorteil (13 vs. 12)")
      assert has_element?(view, "#screen-cheat-sheet", "Meta 45,0 % (200 Spiele)")
      assert has_element?(view, "#screen-cheat-sheet", "Build: Elektrokution")
    end

    test "waits for the game and switches automatically", %{conn: conn} do
      track_me()
      LiveClientFake.put_response({:error, :not_in_game})

      {:ok, view, _html} = live(conn, @screen_path)
      poll(view)

      assert has_element?(view, "#screen-waiting", "Warte auf Spielstart")
      refute has_element?(view, "#screen-in-game")
      refute has_element?(view, "#nav-bar")

      LiveClientFake.reset()
      poll(view)

      refute has_element?(view, "#screen-waiting")
      assert has_element?(view, "#screen-in-game")
      assert has_element?(view, "#screen-comparison", "Item-Vorteil")
    end

    test "another player at the PC keeps waiting", %{conn: conn} do
      track_me()
      raw = LiveClientFake.fixture()

      LiveClientFake.put_response(
        {:ok, put_in(raw, ["activePlayer", "riotId"], "Someone Else#EUW")}
      )

      {:ok, view, _html} = live(conn, @screen_path)
      poll(view)

      assert has_element?(view, "#screen-waiting", "Am PC spielt gerade Someone Else#EUW")
    end

    test "untracked player gets a hint instead of polling", %{conn: conn} do
      {:ok, view, _html} = live(conn, @screen_path)

      assert has_element?(view, "#screen-not-tracked", "Spieler nicht gespeichert")
      refute has_element?(view, "#nav-bar")
    end
  end

  defp count_li(html), do: length(String.split(html, "<li")) - 1
end
