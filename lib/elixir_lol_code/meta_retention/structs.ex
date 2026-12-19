defmodule ElixirLolCode.MetaRetention.Run do
  @moduledoc """
  Ergebnis einer Bereinigung (`MetaRetention.run/2`), dauerhaft im `CrawlStore`
  (Schlüssel `"retention"`).

  - `at`: Zeitpunkt der Bereinigung.
  - `deleted_patches`: gelöschte Patches (neuester zuerst), `[]` wenn keiner zu alt war.
  - `deleted_matches`: gelöschte gemerkte Match-IDs (= gezählte Spiele dieser Patches).
  - `deleted_jobs`: gelöschte abgeschlossene Einträge der Warteschlange.
  """
  defstruct at: nil, deleted_patches: [], deleted_matches: 0, deleted_jobs: 0

  @type t :: %__MODULE__{
          at: DateTime.t() | nil,
          deleted_patches: [String.t()],
          deleted_matches: non_neg_integer(),
          deleted_jobs: non_neg_integer()
        }
end

defmodule ElixirLolCode.MetaRetention.Storage do
  @moduledoc """
  Speicherbelegung für die Oberfläche (`MetaRetention.storage/0`).

  - `db_bytes`: Größe der Datenbank auf der Platte (inkl. `-wal`/`-shm`), `0` ohne Datei.
  - `patches`: Patches mit Meta-Daten, neuester zuerst.
  - `games`: gezählte Spiele über alle Patches.
  - `rows`: Zeilen je Meta-Tabelle (`seen_matches`, `champion_stats`, `matchup_stats`,
    `build_stats`) und `crawl_jobs` (Warteschlange inkl. abgeschlossener).
  - `last_run`: letzte Bereinigung oder `nil`.
  - `keep_patches`: wie viele Patches behalten werden.
  """
  defstruct db_bytes: 0, patches: [], games: 0, rows: %{}, last_run: nil, keep_patches: 2

  @type t :: %__MODULE__{
          db_bytes: non_neg_integer(),
          patches: [String.t()],
          games: non_neg_integer(),
          rows: %{atom() => non_neg_integer()},
          last_run: ElixirLolCode.MetaRetention.Run.t() | nil,
          keep_patches: pos_integer()
        }
end
