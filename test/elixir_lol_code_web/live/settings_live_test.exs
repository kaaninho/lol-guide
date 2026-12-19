defmodule ElixirLolCodeWeb.SettingsLiveTest do
  # Globaler Settings-/Match-Store, App-Umgebung, :persistent_term → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ElixirLolCode.Adapters.{CrawlStoreMemory, MatchStoreMemory, SettingsStoreMemory}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.{Dashboard, PostGame, Settings}
  alias ElixirLolCode.Settings.LogFilter

  setup do
    SettingsStoreMemory.reset()
    MatchStoreMemory.reset()
    CrawlStoreMemory.reset()
    previous = LogFilter.enabled()

    on_exit(fn ->
      SettingsStoreMemory.reset()
      Settings.apply()
      LogFilter.put_enabled(previous)
    end)

    :ok
  end

  test "renders all sections", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/settings")

    for id <-
          ~w(settings-player settings-client settings-crawler settings-sync settings-retention settings-post-game settings-logs) do
      assert has_element?(view, "#" <> id)
    end

    assert html =~ "Warnungen und Fehler werden immer angezeigt"
    assert has_element?(view, "#log-filter-inactive")
    assert has_element?(view, ~s|#nav-settings[aria-current="page"]|)
  end

  test "the nav bar links to the settings page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/search")
    assert has_element?(view, ~s|#nav-settings[href="/settings"]|, "Einstellungen")

    {:ok, _view, html} =
      view |> element("#nav-settings") |> render_click() |> follow_redirect(conn)

    assert html =~ "Server-Ausgaben"
  end

  describe "server output switches" do
    test "toggling a category stores it and makes it effective", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/settings")
      assert has_element?(view, ~s|#log-switch-sql[aria-checked="false"]|)

      view |> element("#log-switch-sql") |> render_click()

      assert has_element?(view, ~s|#log-switch-sql[aria-checked="true"]|)
      assert SettingsStoreMemory.get("log_categories")["sql"] == true
      assert LogFilter.enabled().sql == true

      event = %{level: :debug, meta: %{mfa: {Ecto.Adapters.SQL, :log, 4}}}
      assert LogFilter.filter(event, nil) == :ignore

      view |> element("#log-switch-sql") |> render_click()
      assert LogFilter.filter(event, nil) == :stop
    end

    test "all on / all off", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/settings")

      view |> element("#logs-all-on") |> render_click()
      assert Enum.all?(Settings.log_categories(), & &1.enabled)
      assert has_element?(view, ~s|#log-switch-other[aria-checked="true"]|)

      view |> element("#logs-all-off") |> render_click()
      refute Enum.any?(Settings.log_categories(), & &1.enabled)
    end
  end

  describe "app settings" do
    test "default player select changes Dashboard.default_player/0", %{conn: conn} do
      for {puuid, name} <- [{"P1", "Kaaninho"}, {"P2", "Zweit"}] do
        MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
          puuid: puuid,
          game_name: name,
          tag_line: "EUW",
          platform: "euw1"
        })
      end

      {:ok, view, _html} = live(conn, ~p"/settings")
      assert has_element?(view, "#default-player-select option", "Zweit#EUW")

      view
      |> element("#form-default_player")
      |> render_change(%{"field" => "default_player", "value" => "euw1|Zweit#EUW"})

      assert has_element?(view, "#saved-default_player")
      assert Dashboard.default_player().game_name == "Zweit"

      view |> element("#reset-default_player") |> render_click()
      assert Dashboard.default_player().game_name == "Kaaninho"
      refute has_element?(view, "#reset-default_player")
    end

    test "invalid values show an error and are not stored", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/settings")

      view |> element("#form-tiers") |> render_change(%{"field" => "tiers", "value" => [""]})

      assert has_element?(view, "#error-tiers", "Mindestens eine Liga")
      assert SettingsStoreMemory.get("app") == nil
    end

    test "crawler values, retention, sync interval and post game take effect", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/settings")

      view
      |> element("#form-tiers")
      |> render_change(%{"field" => "tiers", "value" => ["", "GOLD", "PLATINUM"]})

      view
      |> element("#form-pool_share")
      |> render_change(%{"field" => "pool_share", "value" => "30"})

      view
      |> element("#form-keep_patches")
      |> render_change(%{"field" => "keep_patches", "value" => "3"})

      view
      |> element("#form-post_game_delay_ms")
      |> render_change(%{"field" => "post_game_delay_ms", "value" => "5"})

      view |> element("#post-game-switch") |> render_click()

      assert Application.get_env(:elixir_lol_code, :meta_crawl)[:tiers] == ~w(GOLD PLATINUM)
      assert Application.get_env(:elixir_lol_code, :meta_crawl)[:pool_share] == 0.3
      assert has_element?(view, "#pool-share-value", "30 %")
      assert ElixirLolCode.MetaRetention.config()[:keep_patches] == 3
      assert PostGame.sync_delay_ms() == 300_000
      refute PostGame.auto_sync?()
      assert has_element?(view, ~s|#post-game-switch[aria-checked="false"]|)
      assert has_element?(view, "#tier-PLATINUM[checked]")

      assert %{"tiers" => ["GOLD", "PLATINUM"], "keep_patches" => 3, "post_game_sync" => false} =
               SettingsStoreMemory.get("app")
    end

    test "background share slider updates the rate limiter", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/settings")

      view
      |> element("#form-background_share")
      |> render_change(%{"field" => "background_share", "value" => "50"})

      assert ElixirLolCode.RateLimiter.budget("europe").background_share == 0.5
      assert has_element?(view, "#background-share-value", "50 %")
    end

    @tag :tmp_dir
    test "lockfile path: save and check show only the port", %{conn: conn, tmp_dir: dir} do
      File.write!(Path.join(dir, "lockfile"), "LeagueClient:1:61234:supergeheim:https")
      {:ok, view, _html} = live(conn, ~p"/settings")

      view |> element("#check-lockfile") |> render_click()
      assert has_element?(view, "#lockfile-check", "Keine Lockfile")

      view
      |> element("#form-lockfile_path")
      |> render_submit(%{"field" => "lockfile_path", "value" => dir})

      html = view |> element("#check-lockfile") |> render_click()
      assert has_element?(view, "#lockfile-check", "Port 61234")
      refute html =~ "supergeheim"

      assert Application.get_env(:elixir_lol_code, ElixirLolCode.Adapters.ChampSelectHttp)[
               :lockfile_path
             ] == dir <> "/lockfile"
    end
  end
end
