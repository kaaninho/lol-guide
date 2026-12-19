defmodule ElixirLolCode.Goals.Goal do
  @moduledoc """
  Ein Trainingsziel eines Spielers, z. B. „CS @10 ≥ 70“ (Zieltypen: `Goals.Core.kinds/0`).

  - `kind`/`target`: Zieltyp und Zielwert (Vergleich je Typ: ≥ oder ≤).
  - `champion_name`/`role`: optionale Einschränkung (`nil` = alle Champions/Rollen).
  - `archived`: archivierte Ziele werden nicht mehr ausgewertet.
  - `retroactive`: zusätzlich die letzten 20 passenden Spiele VOR `created_at` zeigen
    (Ausgangswert); sonst zählen nur Spiele ab `created_at`.
  """
  @enforce_keys [:puuid, :kind, :target]
  defstruct [
    :id,
    :puuid,
    :kind,
    :target,
    :champion_name,
    :role,
    :created_at,
    archived: false,
    retroactive: false
  ]

  @type t :: %__MODULE__{
          id: pos_integer() | nil,
          puuid: String.t(),
          kind: atom(),
          target: number(),
          champion_name: String.t() | nil,
          role: String.t() | nil,
          created_at: DateTime.t() | nil,
          archived: boolean(),
          retroactive: boolean()
        }
end

defmodule ElixirLolCode.Goals.Result do
  @moduledoc """
  Ein Spiel geprüft gegen ein Ziel: erfüllt (`:met`), verfehlt (`:missed`) oder nicht
  messbar (`:unmeasurable`, Daten fehlen) – mit Ist-Wert (`value`, `nil` ohne Daten;
  bei „kein Tod vor Min. X“ Zeitpunkt des ersten Todes in ms oder `:none`).
  `before_goal?`: Spiel liegt vor dem Anlegen des Ziels (nur bei „rückwirkend“).
  """
  @enforce_keys [:match_id, :status]
  defstruct [
    :match_id,
    :status,
    :value,
    :ended_at,
    :champion_name,
    before_goal?: false
  ]

  @type status :: :met | :missed | :unmeasurable

  @type t :: %__MODULE__{
          match_id: String.t(),
          status: status(),
          value: number() | :none | nil,
          ended_at: DateTime.t() | nil,
          champion_name: String.t() | nil,
          before_goal?: boolean()
        }
end

defmodule ElixirLolCode.Goals.Progress do
  @moduledoc """
  Fortschritt eines Ziels über die betrachteten Spiele (`results`, neueste zuerst).

  - `rate_10`/`rate_20`: `%{met, measured, rate}` über die letzten 10/20 Spiele (nicht
    messbare zählen nicht mit; `rate` in Prozent, `nil` ohne messbare Spiele).
  - `strip`: die letzten 20 Ergebnisse, älteste zuerst (für die ✓/✗-Leiste).
  - `current_streak`/`best_streak`: Serien erfüllter Spiele (nicht messbare unterbrechen nicht).
  - `trend`: `:up`/`:down`/`:flat` (letzte 10 messbare vs. die 10 davor, je ≥ 5), sonst `nil`.
  - `history`: gleitende Quote (5 Spiele) der letzten 20 messbaren Spiele, älteste zuerst.
  - `baseline`: Quote der Spiele vor dem Anlegen (nur „rückwirkend“), sonst `nil`.
  """
  alias ElixirLolCode.Goals.{Goal, Result}

  @enforce_keys [:goal]
  defstruct [
    :goal,
    :trend,
    :baseline,
    results: [],
    strip: [],
    rate_10: %{met: 0, measured: 0, rate: nil},
    rate_20: %{met: 0, measured: 0, rate: nil},
    current_streak: 0,
    best_streak: 0,
    history: []
  ]

  @type rate :: %{met: non_neg_integer(), measured: non_neg_integer(), rate: float() | nil}

  @type t :: %__MODULE__{
          goal: Goal.t(),
          results: [Result.t()],
          strip: [Result.t()],
          rate_10: rate(),
          rate_20: rate(),
          current_streak: non_neg_integer(),
          best_streak: non_neg_integer(),
          trend: :up | :down | :flat | nil,
          history: [float()],
          baseline: rate() | nil
        }
end
