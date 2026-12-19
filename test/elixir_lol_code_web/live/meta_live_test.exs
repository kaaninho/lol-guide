defmodule ElixirLolCodeWeb.MetaLiveTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.MetaBoardFixtures

  alias ElixirLolCode.Adapters.{CrawlStoreMemory, MatchStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.{InsightsFactory, MetaCrawl, MetaRetention}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.MetaCrawl.Status
  alias ElixirLolCode.StaticData
  alias ElixirLolCodeWeb.MetaCrawlComponents

  setup do
    MetaStoreMemory.reset()
    MatchStoreMemory.reset()
    StaticData.clear_cache()
    on_exit(&StaticData.clear_cache/0)
    :ok
  end

  defp seed_mid do
    ingest("16.24", "GOLD", [
      champion_stat("Ahri", "MIDDLE", games: 60, wins: 36, kills: 300, deaths: 120),
      champion_stat("Zed", "MIDDLE", games: 50, wins: 24),
      champion_stat("Lux", "MIDDLE", games: 5, wins: 3),
      champion_stat("Garen", "TOP", games: 40, wins: 22),
      matchup_stat("Ahri", "MIDDLE", "Zed",
        games: 25,
        wins: 17,
        timeline_games_10: 25,
        gold_diff_10: 5000
      ),
      build_stat("Ahri", "MIDDLE", :core, "6655-3089-3157", games: 30, wins: 18),
      build_stat("Ahri", "MIDDLE", :keystone, "8112", games: 50, wins: 30),
      build_stat("Ahri", "MIDDLE", :skill_order, "Q>W>E", games: 40, wins: 22)
    ])

    count_matches("16.24", "GOLD", 2)
  end

  test "empty state and placeholder crawler status", %{conn: conn} do
    {:ok, view, html} = live(conn, "/meta")

    assert html =~ "Noch keine Meta-Daten"
    assert html =~ "erste Werte nach etwa"
    assert has_element?(view, "#meta-crawl-status[data-state=disabled]")
    assert render(view) =~ "Deaktiviert"
    refute has_element?(view, "#meta-crawl-status-pause")
    refute has_element?(view, "#meta-crawl-status-resume")
  end

  test "tier list of the default role with low-sample toggle", %{conn: conn} do
    seed_mid()
    {:ok, view, _html} = live(conn, "/meta")

    assert has_element?(view, "#meta-role-MIDDLE.bg-emerald-600")
    assert has_element?(view, "#meta-tier-table-Ahri")
    assert has_element?(view, "#meta-tier-table-Zed")
    refute has_element?(view, "#meta-tier-table-Garen")
    refute has_element?(view, "#meta-low-table")
    assert render(view) =~ "Patch 16.24"

    view |> element("#meta-filter") |> render_change(%{"low" => "true"})
    assert_patch(view, "/meta?low=1&role=MIDDLE")
    assert has_element?(view, "#meta-low-table-Lux")
  end

  test "role switch and tier filter via URL", %{conn: conn} do
    seed_mid()
    {:ok, view, _html} = live(conn, "/meta")

    view |> element("#meta-role-TOP") |> render_click()
    assert_patch(view, "/meta?role=TOP")
    assert has_element?(view, "#meta-tier-table-Garen")

    {:ok, view, _html} = live(conn, "/meta?role=MIDDLE&tier=SILVER")
    refute has_element?(view, "#meta-tier-table")
    refute has_element?(view, "#meta-empty")
    assert has_element?(view, "#meta-tier-thin")
  end

  test "marks and filters the own pool", %{conn: conn} do
    seed_mid()

    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: "me",
        platform: "euw1",
        auto_sync: true
      })

    MatchStoreMemory.put_games(
      for n <- 1..3, do: InsightsFactory.game(match_id: "EUW1_#{n}", champion_name: "Zed")
    )

    {:ok, view, _html} = live(conn, "/meta")
    assert has_element?(view, "#meta-tier-table-Zed[data-pool=true]")
    assert has_element?(view, "#meta-tier-table-Ahri[data-pool=false]")

    {:ok, view, _html} = live(conn, "/meta?pool=1")
    assert has_element?(view, "#meta-tier-table-Zed")
    refute has_element?(view, "#meta-tier-table-Ahri")
  end

  test "champion detail with matchups and builds", %{conn: conn} do
    seed_mid()
    {:ok, view, _html} = live(conn, "/meta")

    view |> element("#meta-tier-table-Ahri a") |> render_click()
    assert_patch(view, "/meta/Ahri?role=MIDDLE")

    assert has_element?(view, "#meta-detail-stats")
    assert has_element?(view, "#meta-good-matchups-table", "Zed")
    assert has_element?(view, "#meta-good-matchups-table", "+200")
    assert has_element?(view, "#meta-core-table", "Ludens Begleiter")
    assert has_element?(view, "#meta-keystone-table", "Elektrokution")
    assert has_element?(view, "#meta-skills-table")

    view |> element("#meta-back") |> render_click()
    assert_patch(view, "/meta?role=MIDDLE")
    assert has_element?(view, "#meta-tier-table")
  end

  test "detail of a champion without games", %{conn: conn} do
    seed_mid()
    {:ok, _view, html} = live(conn, "/meta/Garen?role=MIDDLE")
    assert html =~ "noch keine gezählten Spiele"
  end

  test "live crawler status updates and reloads after the first games", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/meta")
    assert has_element?(view, "#meta-empty")

    seed_mid()

    send(
      view.pid,
      {:meta_crawl,
       %Status{
         state: :running,
         counts: %{players: 12, pending: 40, done: 3, skipped: 1, failed: 0},
         matches_last_hour: 3,
         patches: [%{patch: "16.24", tier: "GOLD", games: 3}]
       }}
    )

    html = render(view)
    assert html =~ "Läuft"
    assert has_element?(view, "#meta-crawl-status-pending", "40")
    assert has_element?(view, "#meta-crawl-status-pause")
    assert has_element?(view, "#meta-crawl-status-patches", "16.24")
    refute has_element?(view, "#meta-empty")
    assert has_element?(view, "#meta-tier-table-Ahri")

    # Pausieren ruft den (Platzhalter-)Crawler auf und zeigt dessen Status
    view |> element("#meta-crawl-status-pause") |> render_click()
    assert has_element?(view, "#meta-crawl-status[data-state=disabled]")
  end

  test "crawler panel shows storage and updates after a cleanup", %{conn: conn} do
    CrawlStoreMemory.reset()
    seed_mid()
    count_matches("16.22", "GOLD", 3)

    {:ok, view, _html} = live(conn, "/meta")
    render_async(view)
    assert has_element?(view, "#meta-crawl-status-storage-patches", "2 Patches")
    assert has_element?(view, "#meta-crawl-status-storage-last-run", "noch nie")
    assert has_element?(view, "#meta-crawl-status-storage-rows", "Spiele")

    {:ok, _run} = MetaRetention.run(DateTime.utc_now(), keep_patches: 1)

    assert has_element?(view, "#meta-crawl-status-storage-patches", "1 Patch")
    assert has_element?(view, "#meta-crawl-status-storage-last-run", "gerade eben")
  end

  test "status published over PubSub reaches the page", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/meta")

    Phoenix.PubSub.broadcast(
      ElixirLolCode.PubSub,
      MetaCrawl.topic(),
      {:meta_crawl, %Status{state: :paused}}
    )

    assert render(view) =~ "Pausiert"
    assert has_element?(view, "#meta-crawl-status-resume")
    view |> element("#meta-crawl-status-resume") |> render_click()
  end

  describe "crawl_status component" do
    test "error state shows the message" do
      html =
        render_component(&MetaCrawlComponents.crawl_status/1,
          status: %Status{state: :error, last_error: "rate_limited"}
        )

      assert html =~ "Fehler"
      assert html =~ "Letzter Fehler: rate_limited"
      assert html =~ "Pausieren"
    end

    test "waiting state and patch table by tier" do
      html =
        render_component(&MetaCrawlComponents.crawl_status/1,
          status: %Status{
            state: :waiting,
            patches: [
              %{patch: "16.9", tier: "GOLD", games: 7},
              %{patch: "16.10", tier: "SILVER", games: 4},
              %{patch: "16.10", tier: "GOLD", games: 5}
            ]
          }
        )

      assert html =~ "Wartet"
      assert html =~ "Insgesamt 16 Spiele"
      # neuester Patch zuerst
      assert :binary.match(html, "16.10") < :binary.match(html, "16.9")
    end

    test "format_bytes/1" do
      assert MetaCrawlComponents.format_bytes(0) == "–"
      assert MetaCrawlComponents.format_bytes(500) == "1 KB"
      assert MetaCrawlComponents.format_bytes(204_800) == "200 KB"
      assert MetaCrawlComponents.format_bytes(88_080_384) == "84 MB"
      assert MetaCrawlComponents.format_bytes(1_288_490_189) == "1,2 GB"
    end
  end
end
