defmodule ElixirLolCode.MetaRetention do
  @moduledoc """
  Imperative Shell: räumt alte Meta-Daten auf und meldet die Speicherbelegung.

  `run/2` löscht alle Patches außer den `keep_patches` neuesten aus dem `MetaStore` und
  abgeschlossene Einträge der Crawler-Warteschlange (`CrawlStore.prune_finished/1`); die
  Regeln stehen in `MetaRetention.Core`. Das Ergebnis liegt dauerhaft im `CrawlStore`
  (Schlüssel `"retention"`) und geht per PubSub raus (`{:meta_retention, %Storage{}}`).
  Kein `VACUUM`: SQLite (`auto_vacuum = none`) nutzt freie Seiten für neue Daten wieder, die
  Datei wächst also nicht weiter, schrumpft aber auch nicht (siehe `docs/STAND.md`).

  Ausgelöst stündlich von `MetaRetention.Worker` (unter `MetaCrawl.Supervisor`).

  Konfiguration `config :elixir_lol_code, :meta_retention`: `enabled` (Worker an/aus),
  `keep_patches` (2), `finished_jobs_days` (7), `interval_ms` (1 h), `initial_delay_ms`.
  """

  require Logger

  alias ElixirLolCode.Meta.Cache
  alias ElixirLolCode.MetaRetention.{Core, Run, Storage}
  alias ElixirLolCode.Ports.{CrawlStore, MetaStore}

  @topic "meta_retention"
  @state_key "retention"

  @doc "PubSub-Thema (`{:meta_retention, %Storage{}}` nach jeder Bereinigung)."
  @spec topic() :: String.t()
  def topic, do: @topic

  @doc "Abonniert Meldungen `{:meta_retention, %Storage{}}`."
  @spec subscribe() :: :ok | {:error, term()}
  def subscribe, do: Phoenix.PubSub.subscribe(ElixirLolCode.PubSub, @topic)

  @doc "Konfiguration `:meta_retention` mit Standardwerten."
  @spec config() :: keyword()
  def config do
    Keyword.merge(Core.defaults(), Application.get_env(:elixir_lol_code, :meta_retention, []))
  end

  @doc """
  Bereinigt einmal. Optionen: `keep_patches`, `finished_jobs_days` (Default: `config/0`),
  `:meta_store`, `:crawl_store` (Default: konfigurierte Ports).
  """
  @spec run(DateTime.t(), keyword()) :: {:ok, Run.t()} | {:error, term()}
  def run(%DateTime{} = now \\ DateTime.utc_now(), opts \\ []) do
    opts = Keyword.merge(config(), opts)
    meta = Keyword.get_lazy(opts, :meta_store, &MetaStore.impl/0)
    crawl = Keyword.get_lazy(opts, :crawl_store, &CrawlStore.impl/0)

    drop =
      meta.patch_summary()
      |> Enum.map(& &1.patch)
      |> Core.patches_to_delete(Keyword.fetch!(opts, :keep_patches))

    with {:ok, deleted_matches} <- meta.delete_patches(drop) do
      deleted_jobs =
        crawl.prune_finished(Core.job_cutoffs(now, Keyword.fetch!(opts, :finished_jobs_days)))

      run = Core.run(now, drop, deleted_matches, deleted_jobs)
      :ok = crawl.put_state(@state_key, Core.encode_run(run))
      if drop != [], do: Cache.clear()
      log(run)

      Phoenix.PubSub.broadcast(
        ElixirLolCode.PubSub,
        @topic,
        {:meta_retention, storage(meta_store: meta, crawl_store: crawl)}
      )

      {:ok, run}
    else
      {:error, reason} = error ->
        Logger.warning("Meta-Bereinigung fehlgeschlagen: #{inspect(reason)}")
        error
    end
  end

  @doc "Aktuelle Speicherbelegung (Datenbankgröße, Patches, Zeilen, letzte Bereinigung)."
  @spec storage(keyword()) :: Storage.t()
  def storage(opts \\ []) do
    meta = Keyword.get_lazy(opts, :meta_store, &MetaStore.impl/0)
    crawl = Keyword.get_lazy(opts, :crawl_store, &CrawlStore.impl/0)

    Core.storage(
      meta.storage(),
      meta.patch_summary(),
      crawl.counts(),
      Core.decode_run(crawl.get_state(@state_key)),
      Keyword.fetch!(config(), :keep_patches)
    )
  end

  defp log(%Run{deleted_patches: [], deleted_jobs: 0}), do: :ok

  defp log(%Run{} = run) do
    Logger.info(
      "Meta-Bereinigung: Patches #{inspect(run.deleted_patches)} (#{run.deleted_matches} Spiele), " <>
        "#{run.deleted_jobs} erledigte Warteschlangen-Einträge gelöscht"
    )
  end
end
