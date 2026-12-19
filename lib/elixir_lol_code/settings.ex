defmodule ElixirLolCode.Settings do
  @moduledoc """
  Shell für App-Einstellungen (Seite `/settings`).

  Derzeit: welche Terminal-Ausgaben des Servers erscheinen („Server-Ausgaben“).
  Gespeichert im `Ports.SettingsStore` (Schlüssel `"log_categories"`), wirksam über den
  primären Logger-Filter `Settings.LogFilter` (Zustand in `:persistent_term`).
  Regeln (Kategorien, Zuordnung, Standardwerte): `Settings.LogCore`.

  Der Filter wird nur installiert, wenn `config :elixir_lol_code, :log_filter, enabled: true`
  (dev); in test/prod bleibt das Logging unverändert, die Schalter werden aber gespeichert.
  Beim App-Start lädt `child_spec/1` (nach Repo und Migrationen) den Zustand und
  installiert den Filter.
  """

  alias ElixirLolCode.Ports.SettingsStore
  alias ElixirLolCode.Settings.{LogCore, LogFilter}

  @log_key "log_categories"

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
    if filter_enabled?(), do: LogFilter.install(), else: :ok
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
