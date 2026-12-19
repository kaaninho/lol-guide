defmodule ElixirLolCode.MetaCrawl do
  @moduledoc """
  Öffentliche Schnittstelle des Meta-Crawlers (für die Oberfläche).

  Der Crawler lädt im Hintergrund Ranked-Spiele von Silber/Gold-Spielern auf EUW
  (bevorzugt Mid/Top und den eigenen Champion-Pool), wertet sie aus (`Meta.Ingest`) und
  verwirft die Rohdaten. Er läuft, sobald der Server läuft (Config
  `:meta_crawl, enabled: true`), mit niedriger Priorität beim Rate-Limiter, und kann
  pausiert werden (Zustand bleibt über Neustarts erhalten).

  Die Arbeit macht `MetaCrawl.Runner` (unter `MetaCrawl.Supervisor`). Läuft er nicht
  (per Config aus), meldet `status/0` `:disabled` mit den Zählern aus den Stores, und
  `pause/0`/`resume/0` merken sich den Schalter für den nächsten Start.

  PubSub: `subscribe/0` → Nachrichten `{:meta_crawl, %MetaCrawl.Status{}}` bei jedem
  Zustandswechsel und höchstens alle ~2 s während des Ladens.
  """

  alias ElixirLolCode.MetaCrawl.{Runner, Status}
  alias ElixirLolCode.MetaCrawl.Runner.Core
  alias ElixirLolCode.Ports.{CrawlStore, MetaStore}

  @topic "meta_crawl"

  @doc "PubSub-Thema der Statusmeldungen."
  @spec topic() :: String.t()
  def topic, do: @topic

  @doc "Aktueller Zustand."
  @spec status() :: Status.t()
  def status do
    Core.status(
      Runner.info(),
      CrawlStore.impl().counts(),
      MetaStore.impl().patch_summary(),
      System.system_time(:millisecond),
      CrawlStore.impl().done_since(DateTime.add(DateTime.utc_now(), -1, :hour))
    )
  end

  @doc "Pausiert den Crawler (dauerhaft, bis `resume/0`)."
  @spec pause() :: :ok
  def pause, do: set_paused(true)

  @doc "Setzt den Crawler fort."
  @spec resume() :: :ok
  def resume, do: set_paused(false)

  @doc "Abonniert Statusmeldungen `{:meta_crawl, %Status{}}`."
  @spec subscribe() :: :ok | {:error, term()}
  def subscribe, do: Phoenix.PubSub.subscribe(ElixirLolCode.PubSub, @topic)

  defp set_paused(paused) do
    result = if paused, do: Runner.pause(), else: Runner.resume()

    case result do
      :ok ->
        :ok

      {:error, :not_running} ->
        :ok = CrawlStore.impl().put_state(Runner.state_key(), Core.saved_state(paused))
        Phoenix.PubSub.broadcast(ElixirLolCode.PubSub, @topic, {:meta_crawl, status()})
        :ok
    end
  end
end
