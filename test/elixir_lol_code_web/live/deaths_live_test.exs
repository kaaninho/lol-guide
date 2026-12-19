defmodule ElixirLolCodeWeb.DeathsLiveTest do
  # Reiter „Tode“ der Erkenntnisse und Todes-Karte der Spielauswertung.
  # Globale Memory-Stores und Caches → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.DeathsFixtures

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    DeathStoreMemory,
    LaneStoreMemory,
    MatchStoreMemory,
    MetaStoreMemory
  }

  alias ElixirLolCode.{Meta, StaticData}
  alias ElixirLolCode.Matches.TrackedPlayer

  @insights "/summoners/euw1/Faker Fan-EUW/insights"
  @review "/summoners/euw1/Faker Fan-EUW/games/"

  setup do
    MatchStoreMemory.reset()
    DeathStoreMemory.reset()
    BuildStoreMemory.reset()
    LaneStoreMemory.reset()
    MetaStoreMemory.reset()
    Meta.clear_cache()
    StaticData.clear_cache()
    on_exit(fn -> Meta.clear_cache() end)
    :ok
  end

  defp river_deaths(n), do: for(i <- 1..n, do: {16 * 60_000 + i * 1000, {5000, 9800}})

  describe "insights tab „Tode“" do
    test "shows patterns, heatmap and distributions; overview has a summary tile", %{conn: conn} do
      store_death_game("EUW1_1", river_deaths(6), ended_at: ~U[2026-12-18 20:00:00Z])
      store_death_game("EUW1_2", river_deaths(6), ended_at: ~U[2026-12-18 21:00:00Z])
      store_death_game("EUW1_3", [], timeline: false, ended_at: ~U[2026-12-18 22:00:00Z])

      {:ok, view, _html} = live(conn, @insights <> "?tab=deaths")
      render_async(view, 2_000)

      assert has_element?(view, "#tab-deaths[aria-current=page]", "Tode")

      assert has_element?(
               view,
               "#death-pattern-list li",
               "100 % deiner Tode zwischen Min. 14 und 25 im Fluss"
             )

      assert has_element?(view, "#death-heatmap-map rect[data-count='12']")
      assert has_element?(view, "#death-by-area li[data-key=river]", "12 · 100 %")
      assert has_element?(view, "#death-by-phase li[data-key=early]", "0 · 0 %")
      assert has_element?(view, "#deaths", "1 Spiel ohne Timeline nicht berücksichtigt")

      {:ok, view, _html} = live(conn, @insights)
      render_async(view, 2_000)

      assert has_element?(
               view,
               ~s|#summary-deaths[href$="?tab=deaths"]|,
               "Ø 6,0 Tode pro Spiel"
             )
    end

    test "global filters apply; too few deaths are reported", %{conn: conn} do
      store_death_game("EUW1_1", river_deaths(12))
      store_death_game("EUW1_2", [{300_000, {6000, 6000}}], champion_name: "Lux")

      {:ok, view, _html} = live(conn, @insights <> "?tab=deaths&champion=Lux")
      render_async(view, 2_000)

      assert has_element?(view, "#death-no-patterns", "Zu wenige Tode für Muster")
      assert has_element?(view, "#death-by-area li[data-key=own_mid]", "1 · 100 %")
      refute has_element?(view, "#death-pattern-list")
    end
  end

  describe "game review" do
    setup do
      {:ok, _} =
        MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
          puuid: "PUUID-ME",
          game_name: "Faker Fan",
          tag_line: "EUW",
          platform: "euw1"
        })

      :ok
    end

    test "small map with the deaths of this game", %{conn: conn} do
      store_death_game("EUW1_1", [{290_000, {5000, 9800}}, {905_000, {6000, 6000}}])

      {:ok, view, _html} = live(conn, @review <> "EUW1_1")
      render_async(view, 2_000)

      assert has_element?(view, "#review-deaths-map circle")
      assert has_element?(view, "#review-deaths-list li", "4:50")
      assert has_element?(view, "#review-deaths-list li", "Fluss")
      assert has_element?(view, "#review-deaths-list li", "15:05")
    end

    test "no deaths and no timeline", %{conn: conn} do
      store_death_game("EUW1_1", [])
      store_death_game("EUW1_2", [], timeline: false)

      {:ok, view, _html} = live(conn, @review <> "EUW1_1")
      render_async(view, 2_000)
      assert has_element?(view, "#review-deaths", "Kein einziger Tod")

      {:ok, view, _html} = live(conn, @review <> "EUW1_2")
      render_async(view, 2_000)
      assert has_element?(view, "#game-review")
      refute has_element?(view, "#review-deaths")
    end
  end
end
