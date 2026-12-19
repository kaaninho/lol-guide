defmodule ElixirLolCode.Settings do
  @moduledoc """
  Shell für App-Einstellungen (Seite `/settings`).

  - **Server-Ausgaben:** welche Terminal-Ausgaben erscheinen. Gespeichert im
    `Ports.SettingsStore` (Schlüssel `"log_categories"`), wirksam über den primären
    Logger-Filter `Settings.LogFilter` (Zustand in `:persistent_term`). Regeln: `Settings.LogCore`.
  - **App-Einstellungen** (Standardspieler, League-Client, Meta-Crawler, Sync, Bereinigung,
    nach dem Spiel): gespeichert werden nur Abweichungen von der Config (Schlüssel `"app"`),
    Regeln in `Settings.AppCore`. Wirksam über `Application.put_env/3` für Module, die ihre
    Config bei jedem Aufruf lesen (Dashboard, ChampSelectHttp, MetaCrawl.Planner,
    MetaRetention, PostGame), sonst über Setter (`RateLimiter.set_background_share/1`,
    `Sync.AutoScheduler.set_interval/1`). Die Config beim ersten `apply/0` bleibt der
    Standard (gemerkt in `:persistent_term`).

  Der Filter wird nur installiert, wenn `config :elixir_lol_code, :log_filter, enabled: true`
  (dev); in test/prod bleibt das Logging unverändert, die Schalter werden aber gespeichert.
  Beim App-Start lädt `child_spec/1` (nach Repo und Migrationen) den Zustand und
  installiert den Filter.
  """

  alias ElixirLolCode.Adapters.ChampSelectHttp
  alias ElixirLolCode.Ports.{MatchStore, SettingsStore}
  alias ElixirLolCode.Settings.{App, AppCore, LogCore, LogFilter}
  alias ElixirLolCode.Sync.AutoScheduler

  @log_key "log_categories"
  @app_key "app"
  @base_env_key {__MODULE__, :base_env}

  # Config-Abschnitt in AppCore → Schlüssel in der App-Umgebung
  @env_keys %{
    dashboard: :dashboard,
    champ_select: ChampSelectHttp,
    meta_crawl: :meta_crawl,
    rate_limiter: ElixirLolCode.RateLimiter,
    auto_sync_interval_ms: :auto_sync_interval_ms,
    meta_retention: :meta_retention,
    post_game: :post_game
  }

  @type log_category :: %{
          key: LogCore.category(),
          label: String.t(),
          description: String.t(),
          enabled: boolean()
        }

  @doc "Alle Ausgabe-Kategorien mit Beschriftung und aktuellem Schalterzustand."
  @spec log_categories() :: [log_category()]
  def log_categories do
    enabled = load_log_categories()
    Enum.map(LogCore.categories(), &Map.put(&1, :enabled, Map.fetch!(enabled, &1.key)))
  end

  @doc "Eine Kategorie ein- oder ausschalten (gespeichert, wirkt sofort)."
  @spec set_log_category(LogCore.category() | String.t(), boolean()) ::
          :ok | {:error, term()}
  def set_log_category(key, on?) when is_boolean(on?) do
    with {:ok, enabled} <- LogCore.put(load_log_categories(), key, on?) do
      save_log_categories(enabled)
    end
  end

  @doc "Alle Kategorien ein- oder ausschalten (gespeichert, wirkt sofort)."
  @spec set_all_log_categories(boolean()) :: :ok | {:error, term()}
  def set_all_log_categories(on?) when is_boolean(on?) do
    save_log_categories(LogCore.all(on?))
  end

  @doc """
  Gespeicherten Zustand laden und wirksam machen; installiert den Logger-Filter, wenn er
  in dieser Umgebung aktiviert ist. Ist der Store nicht lesbar, gelten die Standardwerte.
  """
  @spec apply() :: :ok
  def apply do
    LogFilter.put_enabled(load_log_categories())
    apply_app(app())
    if filter_enabled?(), do: LogFilter.install(), else: :ok
  end

  # -- App-Einstellungen ------------------------------------------------------

  @doc "Wirksame App-Einstellungen."
  @spec app() :: App.t()
  def app, do: AppCore.effective(app_defaults(), load_app())

  @doc "Standardwerte aus der Config (ohne gespeicherte Abweichungen)."
  @spec app_defaults() :: App.t()
  def app_defaults, do: AppCore.defaults(base_env())

  @doc "Felder, die vom Config-Standard abweichen (gespeichert sind)."
  @spec app_overrides() :: MapSet.t(AppCore.field())
  def app_overrides, do: load_app() |> AppCore.overrides() |> Map.keys() |> MapSet.new()

  @doc """
  Eine Einstellung aus einer Formulareingabe setzen (gespeichert, wirkt sofort).
  Leere Eingabe (bei Spieler/Pfad) = zurück auf den Config-Standard.
  """
  @spec put_app_setting(AppCore.field() | String.t(), term()) :: :ok | {:error, String.t()}
  def put_app_setting(field, input) do
    with {:ok, field} <- field(field),
         {:ok, value} <- AppCore.parse(field, input) do
      stored =
        if value == :reset,
          do: AppCore.reset(load_app(), field),
          else: AppCore.put(load_app(), field, value)

      save_app(stored)
    end
  end

  @doc "Eine Einstellung auf den Config-Standard zurücksetzen."
  @spec reset_app_setting(AppCore.field() | String.t()) :: :ok | {:error, String.t()}
  def reset_app_setting(field) do
    with {:ok, field} <- field(field), do: save_app(AppCore.reset(load_app(), field))
  end

  @doc "Getrackte Spieler (Auswahl „Dein Spieler“), nach Name sortiert."
  @spec tracked_players() :: [ElixirLolCode.Matches.TrackedPlayer.t()]
  def tracked_players do
    MatchStore.impl().list_tracked_players([])
    |> Enum.sort_by(&String.downcase("#{&1.game_name}##{&1.tag_line}"))
  end

  @doc """
  Prüft die Lockfile des League-Clients unter dem eingestellten Pfad (oder `path`):
  `{:ok, port}` oder `{:error, :not_found | :invalid_lockfile}`. Das Passwort verlässt
  diese Funktion nie.
  """
  @spec check_lockfile(String.t() | nil) ::
          {:ok, pos_integer()} | {:error, :not_found | :invalid_lockfile}
  def check_lockfile(path \\ nil) do
    path = if path in [nil, ""], do: app().lockfile_path, else: AppCore.lockfile_path(path)

    case File.read(path) do
      {:ok, contents} -> AppCore.lockfile_port(contents)
      {:error, _reason} -> {:error, :not_found}
    end
  end

  @doc """
  Vor dem Start des Repos: Filter mit den Standardwerten installieren (falls aktiviert),
  damit schon die Abfragen der Migrationen nicht im Terminal landen. Den gespeicherten
  Zustand lädt danach `apply/0`.
  """
  @spec preinstall_log_filter() :: :ok
  def preinstall_log_filter do
    if filter_enabled?() do
      LogFilter.put_enabled(LogCore.defaults())
      LogFilter.install()
    else
      :ok
    end
  end

  @doc "Ist der Filter für Terminal-Ausgaben in dieser Umgebung aktiv?"
  @spec log_filter_active?() :: boolean()
  def log_filter_active?, do: filter_enabled?() and LogFilter.installed?()

  @doc "Supervisor-Kind: führt beim Start einmal `apply/0` aus und beendet sich (`:ignore`)."
  def child_spec(_opts) do
    %{id: __MODULE__, start: {__MODULE__, :boot, []}, type: :worker, restart: :temporary}
  end

  @doc false
  def boot do
    __MODULE__.apply()
    :ignore
  end

  defp field(field) when is_atom(field) do
    if field in AppCore.fields(), do: {:ok, field}, else: {:error, "Unbekannte Einstellung."}
  end

  defp field(field) when is_binary(field) do
    case Enum.find(AppCore.fields(), &(Atom.to_string(&1) == field)) do
      nil -> {:error, "Unbekannte Einstellung."}
      field -> {:ok, field}
    end
  end

  defp load_app do
    store().get(@app_key) || %{}
  rescue
    _error -> %{}
  catch
    :exit, _reason -> %{}
  end

  defp save_app(stored) do
    with :ok <- store().put(@app_key, stored) do
      apply_app(app())
    end
  end

  # Wirksame Werte in die App-Umgebung schreiben und laufende Prozesse nachziehen.
  defp apply_app(%App{} = app) do
    env = AppCore.env(base_env(), app)

    for {section, value} <- env do
      Application.put_env(:elixir_lol_code, Map.fetch!(@env_keys, section), value)
    end

    if Process.whereis(ElixirLolCode.RateLimiter),
      do: ElixirLolCode.RateLimiter.set_background_share(app.background_share)

    if app.auto_sync_interval_ms, do: AutoScheduler.set_interval(app.auto_sync_interval_ms)
    :ok
  end

  # Die Config, wie sie vor dem ersten Überschreiben war (= Standardwerte).
  defp base_env do
    case :persistent_term.get(@base_env_key, nil) do
      nil ->
        env =
          Map.new(@env_keys, fn {section, key} ->
            default = if section == :auto_sync_interval_ms, do: nil, else: []
            {section, Application.get_env(:elixir_lol_code, key, default)}
          end)

        :persistent_term.put(@base_env_key, env)
        env

      env ->
        env
    end
  end

  defp load_log_categories do
    LogCore.from_stored(store().get(@log_key))
  rescue
    _error -> LogCore.defaults()
  catch
    :exit, _reason -> LogCore.defaults()
  end

  defp save_log_categories(enabled) do
    with :ok <- store().put(@log_key, LogCore.to_stored(enabled)) do
      LogFilter.put_enabled(enabled)
    end
  end

  defp filter_enabled? do
    :elixir_lol_code |> Application.get_env(:log_filter, []) |> Keyword.get(:enabled, false)
  end

  defp store, do: SettingsStore.impl()
end
