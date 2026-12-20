# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :elixir_lol_code,
  ecto_repos: [ElixirLolCode.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configures the endpoint
config :elixir_lol_code, ElixirLolCodeWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: ElixirLolCodeWeb.ErrorHTML, json: ElixirLolCodeWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: ElixirLolCode.PubSub,
  live_view: [signing_salt: "yvMM1x02"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :elixir_lol_code, ElixirLolCode.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.17.11",
  elixir_lol_code: [
    args:
      ~w(js/app.js --bundle --target=es2017 --outdir=../priv/static/assets --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "3.4.3",
  elixir_lol_code: [
    args: ~w(
      --config=tailwind.config.js
      --input=css/app.css
      --output=../priv/static/assets/app.css
    ),
    cd: Path.expand("../assets", __DIR__)
  ]

# Configures Elixir's Logger
config :logger, :console,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Riot-API-Adapter (Port: ElixirLolCode.Ports.RiotApi): app-weit rate-limitiert,
# der Decorator delegiert an :riot_api_inner.
config :elixir_lol_code, :riot_api, ElixirLolCode.Adapters.RiotRateLimited
config :elixir_lol_code, :riot_api_inner, ElixirLolCode.Adapters.RiotHttp

# Riot-Development-Key: 20 Requests/1 s und 100 Requests/2 min pro Host. Fenster leicht
# gepolstert (Latenz-Jitter zwischen unserer Uhr und Riots Zählung).
config :elixir_lol_code, ElixirLolCode.RateLimiter,
  limits: [{20, 1_100}, {100, 121_000}],
  background_share: 0.7

# Sync: Auto-Sync-Intervall für Spieler mit auto_sync = true
config :elixir_lol_code, :auto_sync_interval_ms, :timer.minutes(15)
config :elixir_lol_code, :match_store, ElixirLolCode.Adapters.MatchStoreEcto
config :elixir_lol_code, :rank_history_store, ElixirLolCode.Adapters.RankHistoryStoreEcto
config :elixir_lol_code, :lane_store, ElixirLolCode.Adapters.LaneStoreEcto
config :elixir_lol_code, :death_store, ElixirLolCode.Adapters.DeathStoreEcto
config :elixir_lol_code, :build_store, ElixirLolCode.Adapters.BuildStoreEcto
config :elixir_lol_code, :meta_store, ElixirLolCode.Adapters.MetaStoreEcto
config :elixir_lol_code, :crawl_store, ElixirLolCode.Adapters.CrawlStoreEcto
config :elixir_lol_code, :settings_store, ElixirLolCode.Adapters.SettingsStoreEcto
config :elixir_lol_code, :goals_store, ElixirLolCode.Adapters.GoalsStoreEcto
config :elixir_lol_code, :notes_store, ElixirLolCode.Adapters.NotesStoreEcto
config :elixir_lol_code, :pick_snapshot_store, ElixirLolCode.Adapters.PickSnapshotStoreEcto

# Filter für Terminal-Ausgaben (Einstellungsseite „Server-Ausgaben“); nur in dev aktiv,
# damit test/prod sich wie bisher verhalten (siehe config/dev.exs).
config :elixir_lol_code, :log_filter, enabled: false

# Meta-Crawler: lädt im Hintergrund Ranked-Spiele von Silber/Gold-Spielern (EUW) und
# zählt sie in die Meta-Daten. `pool_share`: Anteil der Spiele, der auf Mid/Top und den
# eigenen Champion-Pool zielt (Rest breit gestreut).
config :elixir_lol_code, :meta_crawl,
  enabled: true,
  platform: "euw1",
  region: "europe",
  tiers: ~w(SILVER GOLD),
  pool_share: 0.5

# Bereinigung der Meta-Daten (stündlich): nur die `keep_patches` neuesten Patches bleiben,
# erledigte Spiele der Crawler-Warteschlange werden nach `finished_jobs_days` Tagen gelöscht
# (übersprungene/fehlgeschlagene frühestens nach 15 Tagen, siehe MetaRetention.Core).
config :elixir_lol_code, :meta_retention,
  enabled: true,
  keep_patches: 2,
  finished_jobs_days: 7,
  interval_ms: :timer.hours(1)

# Statische Spieldaten (Champion-Namen) aus Data Dragon
config :elixir_lol_code, :game_data, ElixirLolCode.Adapters.DDragonHttp

# Live Client Data API des League-Clients (nur lokal, während eines Spiels auf diesem PC)
config :elixir_lol_code, :live_client, ElixirLolCode.Adapters.LiveClientHttp
config :elixir_lol_code, ElixirLolCode.Adapters.LiveClientHttp, base_url: "https://127.0.0.1:2999"

# Champion-Auswahl über die lokale League-Client-API (nur lesend). Port und Passwort stehen
# im Lockfile des League-Installationsordners (bei jedem Client-Start neu).
config :elixir_lol_code, :champ_select_client, ElixirLolCode.Adapters.ChampSelectHttp

config :elixir_lol_code, ElixirLolCode.Adapters.ChampSelectHttp,
  lockfile_path: "C:/Riot Games/League of Legends/lockfile"

# Übersichtsseite (/): bevorzugter Standardspieler. Ist er nicht getrackt, nimmt die Seite
# den Auto-Sync-Spieler mit den meisten gespeicherten Spielen.
config :elixir_lol_code, :dashboard, default_player: "kaaninho#EUW", default_platform: "euw1"

# Data-Dragon-Standardversion (Bilder), falls keine aus Matches ableitbar ist
config :elixir_lol_code, :ddragon_version, "16.24.1"

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
