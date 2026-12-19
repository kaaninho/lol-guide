defmodule ElixirLolCode.Ports.CrawlStore do
  @moduledoc """
  Port für die Arbeitslisten des Meta-Crawlers: Spieler aus der Rangliste
  (`MetaCrawl.Player`), die Warteschlange der zu ladenden Spiele (`MetaCrawl.MatchJob`)
  und ein kleiner Schlüssel-Wert-Speicher für Zustand (Ranglisten-Cursor, Pause-Schalter).

  Adapter: `ElixirLolCode.Adapters.CrawlStoreEcto` (SQLite) und
  `ElixirLolCode.Adapters.CrawlStoreMemory` (Tests).
  """

  alias ElixirLolCode.MetaCrawl.{MatchJob, Player}

  @doc """
  Legt Spieler an bzw. aktualisiert bei bekannten NUR `tier` und `division`
  (Priorität, Rolle und Zeitpunkte bleiben).
  """
  @callback upsert_players([Player.t()]) :: :ok

  @doc "Ersetzt einen bekannten Spieler vollständig (z. B. neue Priorität, `next_crawl_at`)."
  @callback update_player(Player.t()) :: :ok

  @doc "Einen Spieler lesen."
  @callback get_player(puuid :: String.t()) :: Player.t() | nil

  @doc """
  Spieler, deren Match-Liste fällig ist (`next_crawl_at` `nil` oder `<= now`),
  nach `priority` absteigend, dann `next_crawl_at` aufsteigend (`nil` zuerst), höchstens `limit`.
  """
  @callback due_players(now :: DateTime.t(), limit :: pos_integer()) :: [Player.t()]

  @doc """
  Wie `due_players/2`, aber nur Spieler mit `priority` in `priorities` (z. B. `60..100`) –
  damit eine große Klasse die andere nicht aus dem Limit verdrängt.
  """
  @callback due_players_in(
              now :: DateTime.t(),
              priorities :: Range.t(),
              limit :: pos_integer()
            ) :: [Player.t()]

  @doc """
  Reiht Spiele ein. Bereits bekannte `match_id`s (egal welcher Status) werden ignoriert.
  Gibt die Zahl der NEU eingereihten zurück.
  """
  @callback enqueue_matches([MatchJob.t()]) :: non_neg_integer()

  @doc "Offene Spiele (`:pending`), nach `priority` absteigend, dann Einreihungsreihenfolge."
  @callback next_matches(limit :: pos_integer()) :: [MatchJob.t()]

  @doc """
  Schließt ein Spiel ab. `:done`/`:skipped` setzen den Status. `:failed` erhöht
  `attempts`; unter 3 Versuchen bleibt es `:pending` (kommt erneut dran), ab 3 wird es `:failed`.
  """
  @callback finish_match(match_id :: String.t(), :done | :skipped | :failed) :: :ok

  @doc "Zahl der Spiele, die seit `since` mit `:done` abgeschlossen wurden."
  @callback done_since(since :: DateTime.t()) :: non_neg_integer()

  @doc "Zähler: `%{players: n, pending: n, done: n, skipped: n, failed: n}`."
  @callback counts() :: %{atom() => non_neg_integer()}

  @doc """
  Löscht abgeschlossene Spiele aus der Warteschlange: je Status (`:done`, `:skipped`,
  `:failed`) alle, deren letzte Änderung (Einreihen bzw. Abschluss) VOR dem Stichtag liegt.
  Offene (`:pending`) bleiben immer. Gibt die Zahl der gelöschten zurück. Danach sind die
  Match-IDs wieder einreihbar – die Duplikaterkennung gezählter Spiele liegt beim `MetaStore`.
  """
  @callback prune_finished(%{optional(:done | :skipped | :failed) => DateTime.t()}) ::
              non_neg_integer()

  @doc "Zustandswert lesen (JSON-fähige Map mit String-Schlüsseln) oder `nil`."
  @callback get_state(key :: String.t()) :: map() | nil

  @doc "Zustandswert schreiben (JSON-fähige Map mit String-Schlüsseln)."
  @callback put_state(key :: String.t(), value :: map()) :: :ok

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :crawl_store)
end
