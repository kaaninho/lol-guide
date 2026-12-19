defmodule ElixirLolCode.LiveCompanion.Side do
  @moduledoc """
  Eine Seite des Item-Vergleichs (du oder Lane-Gegner) – nur, was im Spiel per Tab sichtbar ist.

  - `finished_items`: fertige Items (Definition wie `Builds.Core.finished_items/2`), jedes einmal
  - `item_value`: Summe der Gesamtpreise aller Items im Inventar (Annäherung an den Goldstand)
  """
  defstruct [
    :champion_id,
    :champion_name,
    level: 0,
    finished_items: [],
    finished_count: 0,
    item_value: 0
  ]

  @type t :: %__MODULE__{
          champion_id: String.t() | nil,
          champion_name: String.t() | nil,
          level: non_neg_integer(),
          finished_items: [pos_integer()],
          finished_count: non_neg_integer(),
          item_value: non_neg_integer()
        }
end

defmodule ElixirLolCode.LiveCompanion.ItemComparison do
  @moduledoc """
  Item-Vergleich mit dem Lane-Gegner (siehe `LiveCompanion.Core.item_comparison/3`).

  - `opponent_basis`: `:position` (gleiche Rolle laut Live-Client) oder `:fallback`
    (Lane-Gegner aus der Heuristik der Seite)
  - `value_diff`/`finished_diff`/`level_diff`: du minus Gegner
  - `verdict`: `:ahead` | `:behind` | `:even` (Items), `level_verdict` ebenso (Level)
  - `breakpoint`: Level 6/11/16, das genau einer von beiden schon erreicht hat, sonst `nil`
  - `summary`: „Du: 2 fertige Items (5.950 g) · Gegner: 1 (3.400 g)“, `advice`: Einschätzung,
    `level_text`: Level-Satz
  """
  @enforce_keys [:me, :opponent]
  defstruct [
    :me,
    :opponent,
    :opponent_basis,
    :breakpoint,
    :summary,
    :advice,
    :level_text,
    value_diff: 0,
    finished_diff: 0,
    level_diff: 0,
    verdict: :even,
    level_verdict: :even
  ]

  @type verdict :: :ahead | :behind | :even

  @type t :: %__MODULE__{
          me: ElixirLolCode.LiveCompanion.Side.t(),
          opponent: ElixirLolCode.LiveCompanion.Side.t(),
          opponent_basis: :position | :fallback,
          value_diff: integer(),
          finished_diff: integer(),
          level_diff: integer(),
          verdict: verdict(),
          level_verdict: verdict(),
          breakpoint: 6 | 11 | 16 | nil,
          summary: String.t(),
          advice: String.t(),
          level_text: String.t()
        }
end

defmodule ElixirLolCode.LiveCompanion.CheatSheet do
  @moduledoc """
  Matchup-Spickzettel für das aktuelle Lane-Duell (siehe `LiveCompanion.Core.cheat_sheet/1`).

  - `meta`: `%{games, win_rate, gold_10, gold_15, timeline_games, source}` aus
    `Meta.matchup/3` oder `nil`
  - `phase`: `:early` (führt früh, verliert insgesamt), `:late` (früh hinten, gewinnt insgesamt),
    `:strong` (früh und insgesamt vorn), `:hard` (früh und insgesamt hinten), `:even` oder
    `:thin` (zu wenige Daten); `phase_text` = Satz dazu
  - `own`: eigene Bilanz mit diesem Champion gegen den Gegner
    (`%{games, wins, losses, win_rate, gold_10, gold_15, cs_15, lane_games, enough?}`)
  - `build`: `%{core, core_origin, keystone, keystone_origin}` – `core`/`keystone` sind
    `%{key, name(s), games, win_rate}` oder `nil`, `*_origin` `:vs_opponent` | `:general` |
    `nil`; `source`/`opponent_source` = `Meta.Source`
  - `short`: 1–3 Kurzzeilen für den Zweitbildschirm
  """
  @enforce_keys [:champion, :opponent]
  defstruct [
    :champion,
    :opponent,
    :champion_name,
    :opponent_name,
    :role,
    :meta,
    :phase_text,
    :own,
    phase: :thin,
    build: %{core: nil, core_origin: nil, keystone: nil, keystone_origin: nil},
    short: []
  ]

  @type phase :: :early | :late | :strong | :hard | :even | :thin

  @type t :: %__MODULE__{
          champion: String.t(),
          opponent: String.t(),
          champion_name: String.t() | nil,
          opponent_name: String.t() | nil,
          role: String.t() | nil,
          meta: map() | nil,
          phase: phase(),
          phase_text: String.t() | nil,
          own: map() | nil,
          build: map(),
          short: [String.t()]
        }
end
