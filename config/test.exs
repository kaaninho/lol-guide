import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :elixir_lol_code, ElixirLolCode.Repo,
  database:
    Path.expand("../elixir_lol_code_test#{System.get_env("MIX_TEST_PARTITION")}.db", __DIR__),
  pool_size: 5,
  pool: Ecto.Adapters.SQL.Sandbox

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :elixir_lol_code, ElixirLolCodeWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "BxCVfArRUbYhXqWHG45EawmNVvZB7pjGxrPD9hZcIYkC2hTcdGqL0MKcQSleuhcl",
  server: false

# In test we don't send emails
config :elixir_lol_code, ElixirLolCode.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Riot-API im Test: Fake-Adapter (test/support/riot_fake.ex)
config :elixir_lol_code, :riot_api, ElixirLolCode.Adapters.RiotFake
config :elixir_lol_code, :riot_api_inner, ElixirLolCode.Adapters.RiotFake
config :elixir_lol_code, :match_store, ElixirLolCode.Adapters.MatchStoreMemory
config :elixir_lol_code, :rank_history_store, ElixirLolCode.Adapters.RankHistoryStoreMemory
config :elixir_lol_code, :lane_store, ElixirLolCode.Adapters.LaneStoreMemory
config :elixir_lol_code, :death_store, ElixirLolCode.Adapters.DeathStoreMemory
config :elixir_lol_code, :build_store, ElixirLolCode.Adapters.BuildStoreMemory
config :elixir_lol_code, :meta_store, ElixirLolCode.Adapters.MetaStoreMemory
config :elixir_lol_code, :crawl_store, ElixirLolCode.Adapters.CrawlStoreMemory
config :elixir_lol_code, :settings_store, ElixirLolCode.Adapters.SettingsStoreMemory
config :elixir_lol_code, :goals_store, ElixirLolCode.Adapters.GoalsStoreMemory
config :elixir_lol_code, :notes_store, ElixirLolCode.Adapters.NotesStoreMemory
config :elixir_lol_code, :pick_snapshot_store, ElixirLolCode.Adapters.PickSnapshotStoreMemory

# Kein Meta-Crawler im Hintergrund während der Tests
config :elixir_lol_code, :meta_crawl,
  enabled: false,
  platform: "euw1",
  region: "europe",
  tiers: ~w(SILVER GOLD),
  pool_share: 0.5

# Keine periodische Meta-Bereinigung während der Tests
config :elixir_lol_code, :meta_retention, enabled: false, keep_patches: 2, finished_jobs_days: 7

config :elixir_lol_code, :game_data, ElixirLolCode.Adapters.GameDataFake
config :elixir_lol_code, :live_client, ElixirLolCode.Adapters.LiveClientFake
config :elixir_lol_code, :champ_select_client, ElixirLolCode.Adapters.ChampSelectFake

config :elixir_lol_code, ElixirLolCode.Adapters.ChampSelectHttp,
  lockfile_path: "test/does-not-exist/lockfile",
  req_options: [plug: {Req.Test, ElixirLolCode.Adapters.ChampSelectHttp}]

config :elixir_lol_code, ElixirLolCode.Adapters.LiveClientHttp,
  base_url: "https://127.0.0.1:2999",
  req_options: [plug: {Req.Test, ElixirLolCode.Adapters.LiveClientHttp}]

config :elixir_lol_code, ElixirLolCode.Adapters.DDragonHttp,
  req_options: [plug: {Req.Test, ElixirLolCode.Adapters.DDragonHttp}, retry: false]

# Sicherheitsnetz: der echte HTTP-Adapter darf im Test nie ins Netz
config :elixir_lol_code, ElixirLolCode.Adapters.RiotHttp,
  req_options: [plug: {Req.Test, ElixirLolCode.Adapters.RiotHttp}, retry: false]

# Kein periodischer Auto-Sync im Test (Scheduler startet nicht)
config :elixir_lol_code, :auto_sync_interval_ms, nil

# Sync nach Spielende (Übersicht) im Test ohne Wartezeit
config :elixir_lol_code, :post_game, sync_delay_ms: 0
