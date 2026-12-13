defmodule ElixirLolCode.Sync.Status do
  @moduledoc """
  Sichtbarer Sync-Zustand eines Spielers (wird per PubSub an `"sync:" <> puuid`
  als `{:sync_status, %Status{}}` gesendet).

    * `state` – `:idle | :syncing | :backfilling | :error`
    * `mode` – Art des laufenden/letzten Laufs: `:incremental | :backfill | nil`
    * `fetched` – in diesem Lauf neu gespeicherte Matches
    * `stored_total` – gespeicherte Solo/Duo-Spiele des Spielers
    * `target` – Ziel des Laufs (Anzahl zu prüfender Match-IDs, Backfill: bis 1000)
    * `error` – Fehlergrund bei `state: :error`
    * `auto_sync` / `backfill_done` – Einstellungen des TrackedPlayers (für die UI)
  """
  @enforce_keys [:puuid]
  defstruct [
    :puuid,
    :mode,
    :target,
    :error,
    :updated_at,
    state: :idle,
    fetched: 0,
    stored_total: 0,
    auto_sync: false,
    backfill_done: false
  ]

  @type state :: :idle | :syncing | :backfilling | :error
  @type mode :: :incremental | :backfill

  @type t :: %__MODULE__{
          puuid: String.t(),
          state: state(),
          mode: mode() | nil,
          fetched: non_neg_integer(),
          stored_total: non_neg_integer(),
          target: non_neg_integer() | nil,
          error: term() | nil,
          updated_at: DateTime.t() | nil,
          auto_sync: boolean(),
          backfill_done: boolean()
        }
end

defmodule ElixirLolCode.Sync.Run do
  @moduledoc """
  Fortschritt eines laufenden Sync-Laufs (intern, wird nur vom `Sync.Core` verändert).

    * `start` – Position in der (neueste-zuerst) Match-ID-Liste der nächsten Seite
    * `limit` – höchstens so viele Positionen werden geprüft
    * `page_size` – maximale Seitengröße (≤ 100)
    * `fetched` / `failed` – gespeicherte bzw. übersprungene Matches
    * `done` – keine weitere Seite nötig
    * `complete` – das Ende der Historie bzw. das Ziel wurde erreicht (für Backfill)
  """
  @enforce_keys [:mode, :limit]
  defstruct [
    :mode,
    :limit,
    start: 0,
    page_size: 100,
    fetched: 0,
    failed: 0,
    done: false,
    complete: false
  ]

  @type t :: %__MODULE__{
          mode: ElixirLolCode.Sync.Status.mode(),
          limit: non_neg_integer(),
          start: non_neg_integer(),
          page_size: 1..100,
          fetched: non_neg_integer(),
          failed: non_neg_integer(),
          done: boolean(),
          complete: boolean()
        }
end
