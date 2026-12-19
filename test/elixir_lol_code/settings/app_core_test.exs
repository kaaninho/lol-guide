defmodule ElixirLolCode.Settings.AppCoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Settings.{App, AppCore}

  @env %{
    dashboard: [default_player: "kaaninho#EUW", default_platform: "euw1"],
    champ_select: [lockfile_path: "C:/Riot Games/League of Legends/lockfile"],
    meta_crawl: [enabled: true, platform: "euw1", tiers: ~w(SILVER GOLD), pool_share: 0.5],
    rate_limiter: [limits: [{20, 1_100}], background_share: 0.7],
    auto_sync_interval_ms: :timer.minutes(15),
    meta_retention: [enabled: true, keep_patches: 2],
    post_game: [sync_delay_ms: :timer.minutes(2)]
  }

  describe "defaults/1" do
    test "take the config values" do
      assert AppCore.defaults(@env) == %App{
               default_player: %{riot_id: "kaaninho#EUW", platform: "euw1"},
               lockfile_path: "C:/Riot Games/League of Legends/lockfile",
               pool_share: 0.5,
               tiers: ~w(SILVER GOLD),
               background_share: 0.7,
               auto_sync_interval_ms: 900_000,
               keep_patches: 2,
               post_game_sync: true,
               post_game_delay_ms: 120_000
             }
    end

    test "fall back to built-in defaults for missing config" do
      empty = Map.new(Map.keys(@env), &{&1, []}) |> Map.put(:auto_sync_interval_ms, nil)

      assert %App{
               default_player: nil,
               pool_share: 0.5,
               tiers: ~w(SILVER GOLD),
               background_share: 0.8,
               auto_sync_interval_ms: nil,
               keep_patches: 2,
               post_game_sync: true,
               post_game_delay_ms: 120_000
             } = AppCore.defaults(empty)
    end
  end

  describe "parse/2" do
    test "default player from the select value, empty = reset" do
      assert AppCore.parse(:default_player, "euw1|Faker Fan#EUW") ==
               {:ok, %{riot_id: "Faker Fan#EUW", platform: "euw1"}}

      assert AppCore.parse("default_player", "") == {:ok, :reset}
      assert {:error, _} = AppCore.parse(:default_player, "kein spieler")
      assert {:error, _} = AppCore.parse(:default_player, "euw1|#EUW")
    end

    test "lockfile path: folder gets /lockfile, backslashes normalized" do
      assert AppCore.parse(:lockfile_path, "D:\\Games\\League of Legends\\") ==
               {:ok, "D:/Games/League of Legends/lockfile"}

      assert AppCore.parse(:lockfile_path, "D:/LoL/LOCKFILE") == {:ok, "D:/LoL/LOCKFILE"}
      assert AppCore.parse(:lockfile_path, "  ") == {:ok, :reset}
    end

    test "shares in percent with ranges" do
      assert AppCore.parse(:pool_share, "35") == {:ok, 0.35}
      assert AppCore.parse(:pool_share, "0") == {:ok, 0.0}
      assert {:error, _} = AppCore.parse(:pool_share, "101")
      assert {:error, _} = AppCore.parse(:pool_share, "abc")
      assert AppCore.parse(:background_share, "60") == {:ok, 0.6}
      assert {:error, _} = AppCore.parse(:background_share, "5")
      assert {:error, _} = AppCore.parse(:background_share, "95")
    end

    test "tiers: only allowed ones, in rank order, at least one" do
      assert AppCore.parse(:tiers, ["", "gold", "IRON", "CHALLENGER"]) == {:ok, ~w(IRON GOLD)}
      assert {:error, _} = AppCore.parse(:tiers, [""])
      assert {:error, _} = AppCore.parse(:tiers, nil)
    end

    test "intervals and counts" do
      assert AppCore.parse(:auto_sync_interval_ms, "30") == {:ok, 1_800_000}
      assert {:error, _} = AppCore.parse(:auto_sync_interval_ms, "7")
      assert AppCore.parse(:keep_patches, "4") == {:ok, 4}
      assert {:error, _} = AppCore.parse(:keep_patches, "0")
      assert AppCore.parse(:post_game_delay_ms, "3") == {:ok, 180_000}
      assert {:error, _} = AppCore.parse(:post_game_delay_ms, "6")
      assert AppCore.parse(:post_game_sync, "false") == {:ok, false}
      assert AppCore.parse(:post_game_sync, "true") == {:ok, true}
      assert {:error, _} = AppCore.parse("nope", "1")
    end
  end

  describe "stored overrides" do
    test "put/effective round-trip through JSON" do
      stored =
        nil
        |> AppCore.put(:default_player, %{riot_id: "A#B", platform: "na1"})
        |> AppCore.put(:tiers, ~w(GOLD))
        |> AppCore.put(:pool_share, 0.25)
        |> AppCore.put(:auto_sync_interval_ms, 300_000)
        |> AppCore.put(:post_game_sync, false)
        |> Jason.encode!()
        |> Jason.decode!()

      app = AppCore.effective(AppCore.defaults(@env), stored)
      assert app.default_player == %{riot_id: "A#B", platform: "na1"}
      assert app.tiers == ~w(GOLD)
      assert app.pool_share == 0.25
      assert app.auto_sync_interval_ms == 300_000
      assert app.post_game_sync == false
      assert app.keep_patches == 2

      assert Map.keys(AppCore.overrides(stored)) |> Enum.sort() ==
               Enum.sort([
                 :default_player,
                 :tiers,
                 :pool_share,
                 :auto_sync_interval_ms,
                 :post_game_sync
               ])
    end

    test "invalid stored values are ignored (config wins)" do
      stored = %{"keep_patches" => 99, "tiers" => ["NOPE"], "pool_share" => "x", "unknown" => 1}
      assert AppCore.overrides(stored) == %{}
      assert AppCore.effective(AppCore.defaults(@env), stored) == AppCore.defaults(@env)
      assert AppCore.overrides(nil) == %{}
    end

    test "reset removes an override" do
      stored = AppCore.put(%{}, :keep_patches, 3)
      assert AppCore.reset(stored, :keep_patches) == %{}
    end
  end

  describe "env/2" do
    test "merges the effective values into the config sections" do
      app = %{
        AppCore.defaults(@env)
        | tiers: ~w(GOLD PLATINUM),
          keep_patches: 3,
          post_game_sync: false
      }

      env = AppCore.env(@env, app)

      assert env.meta_crawl[:tiers] == ~w(GOLD PLATINUM)
      assert env.meta_crawl[:platform] == "euw1"
      assert env.meta_retention[:keep_patches] == 3
      assert env.meta_retention[:enabled] == true
      assert env.post_game[:enabled] == false
      assert env.rate_limiter[:limits] == [{20, 1_100}]
      assert env.dashboard == @env.dashboard
      assert env.auto_sync_interval_ms == 900_000
    end

    test "unchanged values reproduce the config" do
      env = AppCore.env(@env, AppCore.defaults(@env))
      assert env.dashboard == @env.dashboard
      assert env.auto_sync_interval_ms == @env.auto_sync_interval_ms
      assert env.meta_crawl[:tiers] == @env.meta_crawl[:tiers]
    end

    test "a disabled auto sync stays disabled" do
      env = Map.put(@env, :auto_sync_interval_ms, nil)
      assert AppCore.env(env, AppCore.defaults(env)).auto_sync_interval_ms == nil
    end
  end

  describe "lockfile_port/1" do
    test "returns only the port" do
      assert AppCore.lockfile_port("LeagueClient:1234:54321:geheim:https") == {:ok, 54_321}
      assert AppCore.lockfile_port("kaputt") == {:error, :invalid_lockfile}
      assert AppCore.lockfile_port("a:1:x:pw:https") == {:error, :invalid_lockfile}
    end
  end
end
