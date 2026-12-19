defmodule ElixirLolCode.MetaCrawl do
  @moduledoc """
  Öffentliche Schnittstelle des Meta-Crawlers (für die Oberfläche).

  Der Crawler lädt im Hintergrund Ranked-Spiele von Silber/Gold-Spielern auf EUW
  (bevorzugt Mid/Top und den eigenen Champion-Pool), wertet sie aus (`Meta.Ingest`) und
  verwirft die Rohdaten. Er läuft, sobald der Server läuft (Config
  `:meta_crawl, enabled: true`), mit niedriger Priorität beim Rate-Limiter, und kann
  pausiert werden (Zustand bleibt über Neustarts erhalten).

  PubSub: `subscribe/0` → Nachrichten `{:meta_crawl, %MetaCrawl.Status{}}` bei jeder
  Änderung.

  FUNDAMENT-PLATZHALTER: Der Runner (`MetaCrawl.Runner`) folgt; bis dahin meldet
  `status/0` `:disabled` und `pause/0`/`resume/0` tun nichts.
  """

  alias ElixirLolCode.MetaCrawl.Status

  @topic "meta_crawl"

  @doc "PubSub-Thema der Statusmeldungen."
  @spec topic() :: String.t()
  def topic, do: @topic

  @doc "Aktueller Zustand."
  @spec status() :: Status.t()
  def status, do: %Status{}

  @doc "Pausiert den Crawler (dauerhaft, bis `resume/0`)."
  @spec pause() :: :ok
  def pause, do: :ok

  @doc "Setzt den Crawler fort."
  @spec resume() :: :ok
  def resume, do: :ok

  @doc "Abonniert Statusmeldungen `{:meta_crawl, %Status{}}`."
  @spec subscribe() :: :ok | {:error, term()}
  def subscribe, do: Phoenix.PubSub.subscribe(ElixirLolCode.PubSub, @topic)
end
