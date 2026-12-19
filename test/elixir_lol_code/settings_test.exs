defmodule ElixirLolCode.SettingsTest do
  # Globaler SettingsStoreMemory und :persistent_term → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.SettingsStoreMemory
  alias ElixirLolCode.Settings
  alias ElixirLolCode.Settings.{LogCore, LogFilter}

  setup do
    SettingsStoreMemory.reset()
    previous = LogFilter.enabled()
    on_exit(fn -> LogFilter.put_enabled(previous) end)
    :ok
  end

  test "log_categories: defaults with labels, all off" do
    categories = Settings.log_categories()
    assert Enum.map(categories, & &1.key) == LogCore.keys()
    assert Enum.all?(categories, &(&1.enabled == false and &1.label != ""))
  end

  test "set_log_category stores the switch and applies it immediately" do
    assert :ok = Settings.set_log_category("sql", true)
    assert SettingsStoreMemory.get("log_categories")["sql"] == true
    assert LogFilter.enabled().sql == true
    assert %{enabled: true} = Enum.find(Settings.log_categories(), &(&1.key == :sql))

    assert :ok = Settings.set_log_category(:sql, false)
    assert LogFilter.enabled().sql == false
  end

  test "unknown categories are rejected" do
    assert {:error, :unknown_category} = Settings.set_log_category("nope", true)
    assert SettingsStoreMemory.get("log_categories") == nil
  end

  test "set_all_log_categories" do
    assert :ok = Settings.set_all_log_categories(true)
    assert Enum.all?(Settings.log_categories(), & &1.enabled)
    assert LogFilter.enabled() == LogCore.all(true)

    assert :ok = Settings.set_all_log_categories(false)
    assert LogFilter.enabled() == LogCore.defaults()
  end

  test "preinstall_log_filter does nothing when the filter is disabled (test)" do
    assert :ok = Settings.preinstall_log_filter()
    refute LogFilter.installed?()
  end

  test "apply loads the stored state (filter stays uninstalled in test)" do
    SettingsStoreMemory.put("log_categories", %{"http" => true})
    LogFilter.put_enabled(LogCore.defaults())

    assert :ok = Settings.apply()
    assert LogFilter.enabled().http == true
    refute LogFilter.installed?()
    refute Settings.log_filter_active?()
  end
end

defmodule ElixirLolCode.SettingsAppTest do
  # Globaler Store, App-Umgebung und Prozesse → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.{MatchStoreMemory, SettingsStoreMemory}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.{Dashboard, PostGame, RateLimiter, Settings}

  setup do
    SettingsStoreMemory.reset()
    MatchStoreMemory.reset()

    on_exit(fn ->
      SettingsStoreMemory.reset()
      Settings.apply()
    end)

    :ok
  end

  defp track(name, tag, platform \\ "euw1") do
    MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
      puuid: "P-#{name}",
      game_name: name,
      tag_line: tag,
      platform: platform,
      auto_sync: false
    })
  end

  test "without overrides the config is in effect" do
    assert Settings.app() == Settings.app_defaults()
    assert Settings.app_overrides() == MapSet.new()
    assert Settings.app().tiers == ~w(SILVER GOLD)
  end

  test "default player: stored and preferred by Dashboard.default_player/0" do
    track("Kaaninho", "EUW")
    track("Zweit", "EUW")

    assert Dashboard.default_player().game_name == "Kaaninho"
    assert :ok = Settings.put_app_setting("default_player", "euw1|Zweit#EUW")
    assert Dashboard.default_player().game_name == "Zweit"
    assert MapSet.member?(Settings.app_overrides(), :default_player)

    assert :ok = Settings.put_app_setting("default_player", "")
    assert Dashboard.default_player().game_name == "Kaaninho"
  end

  test "meta crawler, retention and post game values land in the app env" do
    assert :ok = Settings.put_app_setting("tiers", ["GOLD", "PLATINUM"])
    assert :ok = Settings.put_app_setting("pool_share", "20")
    assert :ok = Settings.put_app_setting("keep_patches", "3")
    assert :ok = Settings.put_app_setting("post_game_sync", "false")
    assert :ok = Settings.put_app_setting("post_game_delay_ms", "4")

    meta_crawl = Application.get_env(:elixir_lol_code, :meta_crawl)
    assert meta_crawl[:tiers] == ~w(GOLD PLATINUM)
    assert meta_crawl[:pool_share] == 0.2
    assert meta_crawl[:enabled] == false
    assert ElixirLolCode.MetaRetention.config()[:keep_patches] == 3
    refute PostGame.auto_sync?()
    assert PostGame.sync_delay_ms() == 240_000

    assert SettingsStoreMemory.get("app")["keep_patches"] == 3
  end

  test "background share is applied to the running rate limiter" do
    assert :ok = Settings.put_app_setting("background_share", "40")
    assert RateLimiter.budget("europe").background_share == 0.4

    assert :ok = Settings.reset_app_setting("background_share")

    assert RateLimiter.budget("europe").background_share ==
             Settings.app_defaults().background_share
  end

  test "invalid input is rejected and nothing is stored" do
    assert {:error, _} = Settings.put_app_setting("keep_patches", "9")
    assert {:error, _} = Settings.put_app_setting("tiers", [""])
    assert {:error, "Unbekannte Einstellung."} = Settings.put_app_setting("nope", "1")
    assert SettingsStoreMemory.get("app") == nil
  end

  test "reset brings back the config value" do
    assert :ok = Settings.put_app_setting("keep_patches", "4")
    assert Settings.app().keep_patches == 4
    assert :ok = Settings.reset_app_setting(:keep_patches)
    assert Settings.app().keep_patches == Settings.app_defaults().keep_patches

    assert ElixirLolCode.MetaRetention.config()[:keep_patches] ==
             Settings.app_defaults().keep_patches
  end

  test "apply restores stored values (e.g. after a restart)" do
    SettingsStoreMemory.put("app", %{"lockfile_path" => "D:/LoL"})
    assert :ok = Settings.apply()

    assert Application.get_env(:elixir_lol_code, ElixirLolCode.Adapters.ChampSelectHttp)[
             :lockfile_path
           ] == "D:/LoL/lockfile"
  end

  @tag :tmp_dir
  test "check_lockfile reports the port, never the password", %{tmp_dir: dir} do
    path = Path.join(dir, "lockfile")
    File.write!(path, "LeagueClient:1:61234:supergeheim:https")

    assert Settings.check_lockfile(dir) == {:ok, 61_234}
    assert Settings.check_lockfile(Path.join(dir, "nichts")) == {:error, :not_found}

    File.write!(path, "kaputt")
    assert Settings.check_lockfile(path) == {:error, :invalid_lockfile}

    assert :ok = Settings.put_app_setting("lockfile_path", dir)
    assert Settings.check_lockfile() == {:error, :invalid_lockfile}
  end
end
