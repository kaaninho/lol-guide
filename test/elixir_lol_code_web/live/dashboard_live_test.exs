defmodule ElixirLolCodeWeb.DashboardLiveTest do
  # Globale Fakes (LiveClient, Memory-Stores, Caches, PubSub-Themen) → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog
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

  alias ElixirLolCode.{Meta, MetaCrawl, StaticData, Sync}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.MetaCrawl.{Runner, Status}
  alias ElixirLolCode.MetaRetention
  alias ElixirLolCode.MetaRetention.{Run, Storage}
  alias ElixirLolCode.RankHistory.Snapshot
  alias ElixirLolCode.Sync.Status, as: SyncStatus

  @puuid "PUUID-ME"

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    LaneStoreMemory.reset()
    RankHistoryStoreMemory.reset()
    MetaStoreMemory.reset()
    CrawlStoreMemory.reset()
    ElixirLolCode.Adapters.GoalsStoreMemory.reset()
    LiveClientFake.reset()
    Meta.clear_cache()
    StaticData.clear_cache()
    key = Application.get_env(:elixir_lol_code, :riot_api_key)
    Application.put_env(:elixir_lol_code, :riot_api_key, "RGAPI-test")

    on_exit(fn ->
      LiveClientFake.reset()
      Meta.clear_cache()
      StaticData.clear_cache()
      Application.put_env(:elixir_lol_code, :riot_api_key, key)
    end)
  end

  defp track_me do
    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: @puuid,
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1",
        last_synced_at: DateTime.add(DateTime.utc_now(), -300, :second)
      })

    :ok
  end

  defp store_games(n, attrs \\ []) do
    games =
      for i <- 1..n do
        game(
          Keyword.merge(
            [
              puuid: @puuid,
              win: i != 1,
              started_at: DateTime.add(~U[2026-12-18 20:00:00Z], -i * 3600, :second),
              opponent_champion_name: "Zed"
            ],
            attrs
          )
        )
      end

    MatchStoreMemory.put_games(games)
  end

  # Seite öffnen und Overview, Crawler-Status und ersten Live-Poll abwarten.
  defp open(conn) do
    {:ok, view, _html} = live(conn, ~p"/")

    with_log(fn ->
      render_async(view, 2_000)
      render_async(view, 2_000)
    end)

    view
  end

  test "empty page with a search form when no player is tracked", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/")

    assert has_element?(view, "#dashboard-empty")
    assert html =~ "Noch ist kein Spieler gespeichert"
    refute has_element?(view, "#dashboard-live")

    assert view
           |> form("#search-form", %{riot_id: "Faker Fan", platform: "euw1"})
           |> render_submit() =~
             "Bitte eine Riot-ID wie Name#TAG eingeben."

    assert {:error, {:live_redirect, %{to: "/summoners/na1/Faker%20Fan-EUW"}}} =
             view
             |> form("#search-form", %{riot_id: "Faker Fan#EUW", platform: "na1"})
             |> render_submit()
  end

  test "tiles for the default player: form, champions in the patch and data", %{conn: conn} do
    track_me()
    LiveClientFake.put_response({:error, :not_in_game})
    store_games(6)

    :ok =
      RankHistoryStoreMemory.record_snapshot(%Snapshot{
        puuid: @puuid,
        queue: :solo_duo,
        tier: "GOLD",
        rank: "II",
        league_points: 42,
        recorded_at: ~U[2026-12-18 21:00:00Z]
      })

    fill_summary(30)
    ingest_rows([champion_stat("Ahri", "MIDDLE", 200, 110)])

    view = open(conn)

    assert has_element?(view, "#dashboard-player", "Faker Fan#EUW")
    assert has_element?(view, "#dashboard-rank", "Gold II · 42 LP")
    assert has_element?(view, "#dashboard-winrate", "83,3 %")
    assert has_element?(view, "#dashboard-winrate", "Letzte 6 Spiele")
    assert has_element?(view, "#dashboard-streak", "1 Niederlage")
    assert has_element?(view, "#dashboard-review", "Niederlage")
    refute has_element?(view, "#dashboard-last-game")

    assert has_element?(
             view,
             ~s|#dashboard-form a[href="/summoners/euw1/Faker%20Fan-EUW/insights"]|
           )

    assert has_element?(view, "#dashboard-champion-Ahri", "83,3 %")
    assert has_element?(view, "#dashboard-champion-Ahri", "55,0 %")
    assert has_element?(view, "#dashboard-strength-Ahri", "stark im Patch")
    assert has_element?(view, ~s|#dashboard-champion-Ahri a[href^="/meta/Ahri"]|)

    assert has_element?(view, "#dashboard-sync[data-state=idle]")
    assert has_element?(view, "#dashboard-last-sync", "vor 5 Min.")
    assert has_element?(view, "#dashboard-crawl[data-state=disabled]")
    assert has_element?(view, "#dashboard-budget", "pro Stunde frei")
    refute has_element?(view, "#dashboard-api-key")
  end

  test "goals tile: rate of the last 10 games per active goal", %{conn: conn} do
    track_me()
    LiveClientFake.put_response({:error, :not_in_game})
    view = open(conn)
    assert has_element?(view, "#dashboard-goals", "Noch keine Ziele")

    # 12 Spiele, 3 Tode in den 4 neuesten, sonst 6 → letzte 10: 4/10
    for i <- 1..12 do
      store_games(1,
        match_id: "EUW1_G#{i}",
        deaths: if(i <= 4, do: 3, else: 6),
        started_at: DateTime.add(~U[2026-12-18 20:00:00Z], -i * 3600, :second)
      )
    end

    {:ok, goal} =
      ElixirLolCode.Adapters.GoalsStoreMemory.create_goal(%ElixirLolCode.Goals.Goal{
        puuid: @puuid,
        kind: :deaths,
        target: 4,
        created_at: ~U[2026-12-01 00:00:00Z]
      })

    view = open(conn)
    assert has_element?(view, "#dashboard-goal-#{goal.id}", "Tode ≤ 4")
    assert has_element?(view, "#dashboard-goal-#{goal.id}", "4/10 · 40 %")

    assert has_element?(
             view,
             ~s|#dashboard-goals a[href="/summoners/euw1/Faker%20Fan-EUW/goals"]|
           )
  end

  test "own values only without meta data", %{conn: conn} do
    track_me()
    LiveClientFake.put_response({:error, :not_in_game})
    store_games(3)

    view = open(conn)

    assert has_element?(view, "#dashboard-champion-Ahri", "Du:")
    refute has_element?(view, "#dashboard-strength-Ahri")
    assert has_element?(view, "#dashboard-no-meta")
  end

  describe "live tile" do
    setup do
      track_me()
      :ok
    end

    test "in game: highlighted with champion, lane opponent, matchup and link", %{conn: conn} do
      store_games(4)
      fill_summary(30)
      ingest_rows([matchup_stat("Ahri", "MIDDLE", "Zed", 100, 45)])

      view = open(conn)
      with_log(fn -> render_async(view, 2_000) end)

      assert has_element?(view, "#dashboard-live[data-state=in_game]")
      assert has_element?(view, "#dashboard-live", "Du bist im Spiel")
      assert has_element?(view, "#dashboard-live-opponent", "Zed")
      assert has_element?(view, "#dashboard-live-winrate", "75,0 % (4 Spiele)")
      assert has_element?(view, "#dashboard-live-meta", "Meta: 45")
      assert has_element?(view, "#dashboard-live-item")
      assert has_element?(view, "#dashboard-live-situational", "Situativ empfohlen")
      assert has_element?(view, "#dashboard-situational li[data-need]")
      assert view |> element("#dashboard-situational") |> render() =~ "Schwere Wunden gegen"
      # Top 1 mit Bild und Stufe
      assert has_element?(view, "#dashboard-situational li img[src*=\"/img/item/\"]")
      assert has_element?(view, "#dashboard-situational li [data-tier-badge]")
      assert view |> element("#dashboard-situational") |> render() |> count_li() == 1

      assert has_element?(
               view,
               ~s|#dashboard-live-link[href="/summoners/euw1/Faker%20Fan-EUW/live"]|
             )
    end

    test "not in game", %{conn: conn} do
      LiveClientFake.put_response({:error, :not_in_game})
      view = open(conn)

      assert has_element?(view, "#dashboard-live[data-state=not_in_game]")
      assert has_element?(view, "#dashboard-live-text", "Nicht im Spiel")
    end

    test "live client errors count as not in game", %{conn: conn} do
      LiveClientFake.put_response({:error, {:http_error, 500}})
      view = open(conn)
      assert has_element?(view, "#dashboard-live[data-state=not_in_game]")

      # Spiel beginnt → nächster Poll zeigt es ohne Neuladen
      LiveClientFake.reset()
      send(view.pid, :dashboard_poll)
      with_log(fn -> render_async(view, 2_000) end)
      assert has_element?(view, "#dashboard-live[data-state=in_game]")
    end

    test "someone else plays on this PC", %{conn: conn} do
      raw = put_in(LiveClientFake.fixture(), ["activePlayer", "riotId"], "Enemy Mid#EUW")
      LiveClientFake.put_response({:ok, raw})
      view = open(conn)

      assert has_element?(view, "#dashboard-live[data-state=other_player]")
      assert has_element?(view, "#dashboard-live-text", "Enemy Mid#EUW")
    end
  end

  describe "last game review tile" do
    setup do
      track_me()
      LiveClientFake.put_response({:error, :not_in_game})
      :ok
    end

    test "shows the review of the newest game with hints and a link to the details", %{
      conn: conn
    } do
      store_games(3, cs_diff_at_10: -8, gold_diff_at_10: 150, gold_diff_at_15: 300)
      fill_summary(30)

      ingest_rows([
        matchup_stat("Ahri", "MIDDLE", "Zed", 100, 50,
          timeline_games_10: 100,
          cs_diff_10: 400,
          gold_diff_10: 15_000
        )
      ])

      [newest | _] = MatchStoreMemory.player_games(@puuid, [])
      view = open(conn)

      assert has_element?(view, "#dashboard-review", "Niederlage")
      assert has_element?(view, "#dashboard-review", "vs. Zed")

      assert has_element?(
               view,
               "#dashboard-review-hints li[data-kind=improve]",
               "CS-Vorsprung bei 10 Min.: -8 – 12 unter dem Meta-Schnitt in diesem Matchup"
             )

      assert has_element?(view, "#dashboard-review-rows-cs_diff_10[data-verdict=bad]")

      assert has_element?(
               view,
               ~s|#dashboard-review-link[href="/summoners/euw1/Faker%20Fan-EUW/games/#{newest.match_id}"]|
             )
    end

    test "without games: honest empty state, refreshed after a sync brought a game", %{
      conn: conn
    } do
      view = open(conn)
      assert has_element?(view, "#dashboard-review-empty")

      topic = "sync:" <> @puuid
      running = %SyncStatus{puuid: @puuid, state: :syncing}
      Phoenix.PubSub.broadcast(ElixirLolCode.PubSub, topic, {:sync_status, running})
      render(view)

      store_games(1, win: true, opponent_champion_name: "Lux")
      idle = %SyncStatus{puuid: @puuid, state: :idle, stored_total: 1}
      Phoenix.PubSub.broadcast(ElixirLolCode.PubSub, topic, {:sync_status, idle})
      render(view)
      with_log(fn -> render_async(view, 2_000) end)

      refute has_element?(view, "#dashboard-review-empty")
      assert has_element?(view, "#dashboard-review", "vs. Lux")
      assert has_element?(view, "#review-note", "Zu wenige Vergleichsdaten")
    end

    test "after the game ends exactly one sync is requested", %{conn: conn} do
      on_exit(&ElixirLolCode.SyncTestHelpers.reset_sync!/0)
      LiveClientFake.reset()
      view = open(conn)
      with_log(fn -> render_async(view, 2_000) end)
      assert has_element?(view, "#dashboard-live[data-state=in_game]")
      refute has_element?(view, "#dashboard-review-pending")

      :ok = Sync.subscribe(@puuid)
      LiveClientFake.put_response({:error, :not_in_game})
      send(view.pid, :dashboard_poll)
      with_log(fn -> render_async(view, 2_000) end)

      assert has_element?(view, "#dashboard-live[data-state=not_in_game]")
      assert_receive {:sync_status, %SyncStatus{state: :syncing}}, 2_000

      # Weitere Polls außerhalb des Spiels stoßen keinen zweiten Sync an.
      send(view.pid, :dashboard_poll)
      with_log(fn -> render_async(view, 2_000) end)

      await_sync_end()
      refute_receive {:sync_status, %SyncStatus{state: :syncing}}, 300
    end

    # Verbraucht alle Statusmeldungen bis zum Ende des Sync-Laufs.
    defp await_sync_end do
      receive do
        {:sync_status, %SyncStatus{state: state}} when state in [:idle, :error] -> :ok
        {:sync_status, _running} -> await_sync_end()
      after
        2_000 -> flunk("sync did not finish")
      end
    end

    test "shows a notice while waiting for the post-game sync", %{conn: conn} do
      config = Application.get_env(:elixir_lol_code, :post_game)
      Application.put_env(:elixir_lol_code, :post_game, sync_delay_ms: 60_000)
      on_exit(fn -> Application.put_env(:elixir_lol_code, :post_game, config) end)

      LiveClientFake.reset()
      view = open(conn)
      with_log(fn -> render_async(view, 2_000) end)

      LiveClientFake.put_response({:error, :not_in_game})
      send(view.pid, :dashboard_poll)
      with_log(fn -> render_async(view, 2_000) end)

      assert has_element?(view, "#dashboard-review-pending", "Spiel beendet")
    end
  end

  describe "data tile" do
    setup do
      track_me()
      LiveClientFake.put_response({:error, :not_in_game})
      :ok
    end

    test "crawler status updates over PubSub and can be paused", %{conn: conn} do
      view = open(conn)

      Phoenix.PubSub.broadcast(
        ElixirLolCode.PubSub,
        MetaCrawl.topic(),
        {:meta_crawl,
         %Status{
           state: :running,
           counts: %{players: 12, pending: 40, done: 1234, skipped: 1, failed: 0},
           matches_last_hour: 321
         }}
      )

      assert render(view) =~ "Läuft"
      assert has_element?(view, "#dashboard-crawl-pending", "40")
      assert has_element?(view, "#dashboard-crawl-done", "1.234")
      assert has_element?(view, "#dashboard-crawl-hour", "321")

      view |> element("#dashboard-crawl-pause") |> render_click()
      assert CrawlStoreMemory.get_state(Runner.state_key()) == %{"paused" => true}

      Phoenix.PubSub.broadcast(
        ElixirLolCode.PubSub,
        MetaCrawl.topic(),
        {:meta_crawl, %Status{state: :paused}}
      )

      assert has_element?(view, "#dashboard-crawl-resume")
      view |> element("#dashboard-crawl-resume") |> render_click()
      assert CrawlStoreMemory.get_state(Runner.state_key()) == %{"paused" => false}
    end

    test "storage line: database size, meta patches and last cleanup", %{conn: conn} do
      view = open(conn)
      Phoenix.PubSub.broadcast(ElixirLolCode.PubSub, MetaCrawl.topic(), {:meta_crawl, %Status{}})

      # Erst die gemessene Belegung (Memory-Store: keine Datei, nie bereinigt) …
      assert render_async(view) =~ "Datenbank"
      assert has_element?(view, "#dashboard-storage-size", "–")
      assert has_element?(view, "#dashboard-storage-patches", "0 Patches")
      assert has_element?(view, "#dashboard-storage-last-run", "noch nie")

      # … dann die Meldung nach einer Bereinigung.
      Phoenix.PubSub.broadcast(
        ElixirLolCode.PubSub,
        MetaRetention.topic(),
        {:meta_retention,
         %Storage{
           db_bytes: 88_080_384,
           patches: ["16.24", "16.23"],
           last_run: %Run{at: DateTime.add(DateTime.utc_now(), -750, :second)}
         }}
      )

      assert has_element?(view, "#dashboard-storage-size", "84 MB")
      assert has_element?(view, "#dashboard-storage-patches", "2 Patches")
      assert has_element?(view, "#dashboard-storage-last-run", "vor 12 Min.")
    end

    test "expired API key shows a red hint", %{conn: conn} do
      view = open(conn)
      refute has_element?(view, "#dashboard-api-key")

      Phoenix.PubSub.broadcast(
        ElixirLolCode.PubSub,
        MetaCrawl.topic(),
        {:meta_crawl,
         %Status{state: :error, last_error: "Riot-API: API-Key ungültig oder abgelaufen"}}
      )

      assert has_element?(view, "#dashboard-api-key[data-state=invalid]", "API-Key erneuern")
    end

    test "missing API key", %{conn: conn} do
      Application.put_env(:elixir_lol_code, :riot_api_key, nil)
      view = open(conn)
      assert has_element?(view, "#dashboard-api-key[data-state=missing]", "RIOT_API_KEY")
    end

    test "a finished sync reloads form and champions", %{conn: conn} do
      view = open(conn)
      assert has_element?(view, "#dashboard-form", "Noch keine gespeicherten Spiele")

      topic = "sync:" <> @puuid
      running = %SyncStatus{puuid: @puuid, state: :syncing, fetched: 2}
      Phoenix.PubSub.broadcast(ElixirLolCode.PubSub, topic, {:sync_status, running})
      assert has_element?(view, "#dashboard-sync[data-state=syncing]")

      store_games(2)
      idle = %SyncStatus{puuid: @puuid, state: :idle, stored_total: 2}
      Phoenix.PubSub.broadcast(ElixirLolCode.PubSub, topic, {:sync_status, idle})
      render(view)
      with_log(fn -> render_async(view, 2_000) end)

      assert has_element?(view, "#dashboard-sync[data-state=idle]")
      assert has_element?(view, "#dashboard-winrate", "Letzte 2 Spiele")
    end
  end

  defp count_li(html), do: length(String.split(html, "<li")) - 1
end
