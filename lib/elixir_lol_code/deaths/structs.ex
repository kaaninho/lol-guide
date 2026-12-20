defmodule ElixirLolCode.Deaths.Death do
  @moduledoc """
  Ein eigener Tod in einem Spiel, abgeleitet aus der gespeicherten Timeline
  (`Deaths.Core.derive/2`). Gespeichert werden nur Fakten; Phase, Kartenbereich und
  Situation bestimmt `Deaths.Core.classify/1` beim Auswerten.

  - `at_ms`: Zeitpunkt im Spiel (ms)
  - `x`, `y`: Kartenposition (Riot-Koordinaten 0..~15000, `nil` ohne Position)
  - `team_id`: eigene Seite (100 = blau unten links, 200 = rot oben rechts)
  - `enemies`: beteiligte Gegner (Killer + Assists; 0 = Turm/Vasallen)
  - `allies_nearby`: Mitspieler im Umkreis laut nächstgelegenem Participant-Frame
    (`nil`, wenn Frame oder Position fehlen)
  - `traded`: eigener Kill oder Assist kurz vor dem Tod
  - `killer_champion`: Champion des Killers (`nil` bei Turm/Vasallen)
  """
  @enforce_keys [:match_id, :at_ms]
  defstruct [
    :match_id,
    :at_ms,
    :x,
    :y,
    :team_id,
    :killer_champion,
    :allies_nearby,
    enemies: 0,
    traded: false
  ]

  @type t :: %__MODULE__{
          match_id: String.t(),
          at_ms: non_neg_integer(),
          x: integer() | nil,
          y: integer() | nil,
          team_id: 100 | 200 | nil,
          killer_champion: String.t() | nil,
          allies_nearby: non_neg_integer() | nil,
          enemies: non_neg_integer(),
          traded: boolean()
        }
end

defmodule ElixirLolCode.Deaths.GameDeaths do
  @moduledoc """
  Alle eigenen Tode EINES Spiels aus Sicht des getrackten Spielers (`deaths` nach Zeit
  aufsteigend, leer bei einem Spiel ohne Tod). Nur Spiele mit brauchbarer Timeline.
  """
  @enforce_keys [:match_id, :puuid]
  defstruct [:match_id, :puuid, deaths: []]

  @type t :: %__MODULE__{
          match_id: String.t(),
          puuid: String.t(),
          deaths: [ElixirLolCode.Deaths.Death.t()]
        }
end

defmodule ElixirLolCode.Deaths.Analysis do
  @moduledoc """
  Auswertung der Tode einer Auswahl von Spielen (`Deaths.Core.analyze/3`).

  - `games`: Spiele mit Timeline in der Auswahl, `games_without_timeline`: ohne
  - `deaths_total`, `avg_per_game` (1 Nachkommastelle, `nil` ohne Spiele)
  - `by_phase`, `by_area`, `by_situation`, `by_trade`: Verteilungen
    `%{key, label, count, share}` (Anteil in Prozent, 1 Nachkommastelle)
  - `grid`: Rasterdichte `%{col, row, count}` (nur belegte Zellen, Sicht der blauen Seite,
    Zeile 0 = unten), `grid_size`: Zellen je Achse
  - `points`: alle Tode mit Position, auf die blaue Seite gespiegelt (`classified/0`)
  - `patterns`: Top-Muster als Sätze (leer bei zu wenig Daten)
  - `summary`: Kurzfazit als Teilaussagen `[%{tone, text}]` (je Teil ein eigener Ton)
  """
  defstruct games: 0,
            games_without_timeline: 0,
            deaths_total: 0,
            avg_per_game: nil,
            by_phase: [],
            by_area: [],
            by_situation: [],
            by_trade: [],
            grid: [],
            grid_size: 10,
            points: [],
            patterns: [],
            summary: []

  @type bucket :: %{key: atom(), label: String.t(), count: non_neg_integer(), share: float()}

  @type t :: %__MODULE__{
          games: non_neg_integer(),
          games_without_timeline: non_neg_integer(),
          deaths_total: non_neg_integer(),
          avg_per_game: float() | nil,
          by_phase: [bucket()],
          by_area: [bucket()],
          by_situation: [bucket()],
          by_trade: [bucket()],
          grid: [%{col: non_neg_integer(), row: non_neg_integer(), count: pos_integer()}],
          grid_size: pos_integer(),
          points: [map()],
          patterns: [String.t()],
          summary: [%{tone: :positive | :negative | :neutral, text: String.t()}]
        }
end
