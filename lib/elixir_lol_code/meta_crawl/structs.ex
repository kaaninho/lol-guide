defmodule ElixirLolCode.MetaCrawl.Player do
  @moduledoc """
  Ein Spieler aus der Rangliste (Silber/Gold), dessen Ranked-Spiele der Meta-Crawler lädt.

  - `tier`/`division`: aus `league-v4` (`"SILVER"`/`"GOLD"`, `"I"`..`"IV"`).
  - `main_role`: häufigste `teamPosition` aus bereits ausgewerteten Spielen, `nil` = unbekannt.
  - `priority`: 0..100, höher = früher dran (Mid/Top und eigener Champion-Pool bevorzugt).
  - `next_crawl_at`: wann seine Match-ID-Liste wieder abgefragt werden darf (`nil` = sofort).
  """
  @enforce_keys [:puuid, :platform, :tier]
  defstruct [
    :puuid,
    :platform,
    :tier,
    :division,
    :main_role,
    :next_crawl_at,
    :last_crawled_at,
    priority: 50
  ]

  @type t :: %__MODULE__{
          puuid: String.t(),
          platform: String.t(),
          tier: String.t(),
          division: String.t() | nil,
          main_role: String.t() | nil,
          next_crawl_at: DateTime.t() | nil,
          last_crawled_at: DateTime.t() | nil,
          priority: 0..100
        }
end

defmodule ElixirLolCode.MetaCrawl.MatchJob do
  @moduledoc """
  Ein Spiel in der Warteschlange des Meta-Crawlers.

  - `tier`: Liga des Spielers, über den das Spiel gefunden wurde (Matchmaking ⇒ gute
    Näherung für das ganze Spiel).
  - `region`: Routing-Region für match-v5 (`"europe"`).
  - `status`: `:pending` → `:done` (gezählt) | `:skipped` (falsche Queue, Remake, schon
    gezählt …) | `:failed` (nach 3 Fehlversuchen).
  """
  @enforce_keys [:match_id, :region, :tier]
  defstruct [
    :match_id,
    :region,
    :tier,
    :source_puuid,
    priority: 50,
    status: :pending,
    attempts: 0
  ]

  @type status :: :pending | :done | :skipped | :failed

  @type t :: %__MODULE__{
          match_id: String.t(),
          region: String.t(),
          tier: String.t(),
          source_puuid: String.t() | nil,
          priority: 0..100,
          status: status(),
          attempts: non_neg_integer()
        }
end

defmodule ElixirLolCode.MetaCrawl.Status do
  @moduledoc """
  Zustand des Meta-Crawlers für die Oberfläche (`MetaCrawl.status/0`, PubSub).

  - `state`: `:running` (lädt), `:waiting` (kein Kontingent/keine Arbeit, versucht es
    gleich wieder), `:paused` (vom Nutzer pausiert), `:disabled` (per Config aus),
    `:error` (letzter Versuch fehlgeschlagen, `last_error` gesetzt).
  - `counts`: `CrawlStore.counts/0`.
  - `matches_last_hour`: in der letzten Stunde gezählte Spiele.
  - `patches`: `MetaStore.patch_summary/0`.
  """
  defstruct state: :disabled,
            counts: %{players: 0, pending: 0, done: 0, skipped: 0, failed: 0},
            matches_last_hour: 0,
            patches: [],
            last_error: nil,
            updated_at: nil

  @type state :: :running | :waiting | :paused | :disabled | :error

  @type t :: %__MODULE__{
          state: state(),
          counts: %{atom() => non_neg_integer()},
          matches_last_hour: non_neg_integer(),
          patches: [%{patch: String.t(), tier: String.t(), games: non_neg_integer()}],
          last_error: String.t() | nil,
          updated_at: DateTime.t() | nil
        }
end
