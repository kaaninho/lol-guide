defmodule ElixirLolCode.Insights.Row do
  @moduledoc """
  Eine Zeile einer Auswertung, z. B. "Ahri vs. Zed" oder "Stunde 21".

  - `key`: Gruppierungsschlüssel (siehe Doku der jeweiligen Core-Funktion)
  - `label`: fertiger Anzeigetext
  - `win_rate`, `confidence`: Prozent 0..100 (1 Nachkommastelle);
    `confidence` = Wilson-Untergrenze (95 %) in Prozent
  - `low_sample`: `games < min_games`
  - `metrics`: zusätzliche Kennzahlen je Auswertung (Atom-Keys, Floats 1-2 Nachkommastellen)
  """
  @enforce_keys [:key, :label]
  defstruct [
    :key,
    :label,
    games: 0,
    wins: 0,
    losses: 0,
    win_rate: 0.0,
    confidence: 0.0,
    low_sample: true,
    metrics: %{}
  ]

  @type t :: %__MODULE__{
          key: term(),
          label: String.t(),
          games: non_neg_integer(),
          wins: non_neg_integer(),
          losses: non_neg_integer(),
          win_rate: float(),
          confidence: float(),
          low_sample: boolean(),
          metrics: %{optional(atom()) => number() | nil}
        }
end

defmodule ElixirLolCode.Insights.Report do
  @moduledoc "Alle Auswertungen eines Spielers. Jede Liste besteht aus `Insights.Row`s."
  defstruct games: 0,
            wins: 0,
            losses: 0,
            win_rate: 0.0,
            champion_pool: [],
            matchups: [],
            synergies: [],
            duo_partners: [],
            game_length: [],
            hours: [],
            weekdays: [],
            tilt: [],
            sessions: [],
            lane_phase: [],
            objectives: [],
            trend: []

  @type rows :: [ElixirLolCode.Insights.Row.t()]
  @type t :: %__MODULE__{
          games: non_neg_integer(),
          wins: non_neg_integer(),
          losses: non_neg_integer(),
          win_rate: float(),
          champion_pool: rows(),
          matchups: rows(),
          synergies: rows(),
          duo_partners: rows(),
          game_length: rows(),
          hours: rows(),
          weekdays: rows(),
          tilt: rows(),
          sessions: rows(),
          lane_phase: rows(),
          objectives: rows(),
          trend: rows()
        }
end
