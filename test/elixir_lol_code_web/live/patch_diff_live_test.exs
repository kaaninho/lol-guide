defmodule ElixirLolCodeWeb.PatchDiffLiveTest do
  @moduledoc "Patch-Vergleich auf der Übersicht (Kachel) und der Meta-Champion-Seite (Abschnitt)."
  # Globale Memory-Adapter, LiveClientFake und Caches → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsFactory
  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    CrawlStoreMemory,
    LaneStoreMemory,
    LiveClientFake,
    MatchStoreMemory,
    MetaStoreMemory,
    RankHistoryStoreMemory
  }

  alias ElixirLolCode.{Meta, StaticData}
  alias ElixirLolCode.Matches.TrackedPlayer

  @puuid "PUUID-ME"

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    LaneStoreMemory.reset()
    RankHistoryStoreMemory.reset()
    MetaStoreMemory.reset()
    CrawlStoreMemory.reset()
    LiveClientFake.reset()
    Meta.clear_cache()
    StaticData.clear_cache()

    on_exit(fn ->
      LiveClientFake.reset()
      Meta.clear_cache()
      StaticData.clear_cache()
    end)
  end

  defp track_me_with_ahri do
    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: @puuid,
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1"
      })

    MatchStoreMemory.put_games(
      for i <- 1..4 do
        game(
          puuid: @puuid,
          champion_name: "Ahri",
          team_position: "MIDDLE",
          started_at: DateTime.add(~U[2026-12-18 20:00:00Z], -i * 3600, :second)
        )
      end
    )
  end

  defp seed_two_patches(opts \\ []) do
    ingest_rows([
      champion_stat("Ahri", "MIDDLE", 300, 180, patch: "16.24", kills: 900, deaths: 600),
      matchup_stat("Ahri", "MIDDLE", "Zed", 60, 42, patch: "16.24"),
      matchup_stat("Ahri", "MIDDLE", "Lux", 10, 5, patch: "16.24"),
      build_stat("Ahri", "MIDDLE", :core, "6655-3089-3157", 60, 36, patch: "16.24"),
      build_stat("Ahri", "MIDDLE", :core, "3152-3089-3157", 30, 15, patch: "16.24"),
      build_stat("Ahri", "MIDDLE", :keystone, "8112", 90, 50, patch: "16.24")
    ])

    ingest_rows([
      champion_stat("Ahri", "MIDDLE", 300, 135, patch: "16.23", kills: 600, deaths: 600),
      matchup_stat("Ahri", "MIDDLE", "Zed", 60, 24, patch: "16.23"),
      matchup_stat("Ahri", "MIDDLE", "Lux", 10, 9, patch: "16.23"),
      build_stat("Ahri", "MIDDLE", :core, "3152-3089-3157", 50, 25, patch: "16.23"),
      build_stat("Ahri", "MIDDLE", :keystone, "8112", 80, 40, patch: "16.23")
    ])

    fill_summary(Keyword.get(opts, :current_games, 500), "16.24")
    fill_summary(400, "16.23")
  end

  describe "dashboard tile" do
    test "win rate trend and new core build per champion, linked to the meta detail", %{
      conn: conn
    } do
      track_me_with_ahri()
      seed_two_patches()

      {:ok, view, _html} = live(conn, ~p"/")
      render_async(view)

      assert has_element?(view, "#dashboard-patch", "Patch 16.24 vs. 16.23 für deine Champions")
      assert has_element?(view, "#dashboard-patch-trend-Ahri[data-trend=up]", "▲ +15,0")
      assert has_element?(view, "#dashboard-patch-Ahri", "60,0 %")
      assert has_element?(view, "#dashboard-patch-Ahri", "vorher 45,0 %")
      assert has_element?(view, "#dashboard-patch-core-Ahri", "neuer Kern-Build")

      assert has_element?(
               view,
               ~s|#dashboard-patch-Ahri a[href="/meta/Ahri?role=MIDDLE#meta-patch-diff"]|
             )

      refute has_element?(view, "#dashboard-patch-new")
    end

    test "new patch hint and honest empty states", %{conn: conn} do
      track_me_with_ahri()
      seed_two_patches(current_games: 10)

      {:ok, view, _html} = live(conn, ~p"/")
      render_async(view)

      assert has_element?(view, "#dashboard-patch-new", "Neuer Patch – noch wenige Daten")
    end

    test "only one patch so far", %{conn: conn} do
      track_me_with_ahri()
      ingest_rows([champion_stat("Ahri", "MIDDLE", 40, 20)])

      {:ok, view, _html} = live(conn, ~p"/")
      render_async(view)

      assert has_element?(view, "#dashboard-patch-single", "kein Vorpatch")
    end
  end

  describe "meta detail section" do
    test "win rate, pick rate, KDA, builds and matchups vs. the previous patch", %{conn: conn} do
      seed_two_patches()

      {:ok, view, _html} = live(conn, ~p"/meta/Ahri?role=MIDDLE")

      assert has_element?(view, "#meta-patch-diff", "Patch 16.24 vs. 16.23")
      assert has_element?(view, "#meta-patch-win-rate", "60,0 %")
      assert has_element?(view, "#meta-patch-win-rate", "45,0 %")
      assert has_element?(view, "#meta-patch-trend[data-trend=up]", "▲ +15,0")
      assert has_element?(view, "#meta-patch-kda", "1,50")
      assert has_element?(view, "#meta-patch-kda", "+0,50")
      assert has_element?(view, "#meta-patch-build-core", "neu beliebt")
      assert has_element?(view, "#meta-patch-build-keystone", "unverändert")
      assert has_element?(view, "#meta-patch-build-first_item", "zu wenige Daten")
      assert has_element?(view, "#meta-patch-matchup-Zed", "+30,0 Pkt.")
      # Lux hat zu wenige Spiele je Patch
      refute has_element?(view, "#meta-patch-matchup-Lux")
      refute has_element?(view, "#meta-patch-new")
    end

    test "new patch hint, too few games and missing previous patch", %{conn: conn} do
      ingest_rows([champion_stat("Ahri", "MIDDLE", 20, 15, patch: "16.24")])
      ingest_rows([champion_stat("Ahri", "MIDDLE", 20, 8, patch: "16.23")])

      {:ok, view, _html} = live(conn, ~p"/meta/Ahri?role=MIDDLE")

      assert has_element?(view, "#meta-patch-new", "Neuer Patch")
      assert has_element?(view, "#meta-patch-trend[data-trend=too_few]", "zu wenige Daten")
      assert has_element?(view, "#meta-patch-matchups-none", "Zu wenige Daten")

      MetaStoreMemory.reset()
      Meta.clear_cache()
      ingest_rows([champion_stat("Ahri", "MIDDLE", 20, 15, patch: "16.24")])

      {:ok, view, _html} = live(conn, ~p"/meta/Ahri?role=MIDDLE")
      assert has_element?(view, "#meta-patch-single", "kein Vorpatch")
    end
  end
end
