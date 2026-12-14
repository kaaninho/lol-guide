defmodule ElixirLolCode.LaneDetails.LaneGame do
  @moduledoc """
  Die Lane-Phase (Minute 1–15) EINES Spiels aus Sicht des getrackten Spielers,
  abgeleitet aus der gespeicherten Timeline (`LaneDetails.Core.derive/2`).

  - `minutes`: immer 15 Einträge (Minute 1..15). Eigene Werte (`gold`, `cs`, `xp`)
    und Diffs "ich minus Lane-Gegner" (`*_diff`); `nil`, wo Spiel- oder Timeline-Länge
    nicht reicht (bzw. der Gegner im Frame fehlt).
  - `deaths`: eigene Tode vor 15:00 – Zeitpunkt (ms), Kartenposition (0..~15000, `nil`
    ohne Position), Champion des Killers (`nil` bei Hinrichtung durch Turm/Vasallen)
    und Anzahl beteiligter Gegner (Killer + Assists).
  - `kills`: eigene Kills vor 15:00.
  """
  @enforce_keys [:match_id, :puuid]
  defstruct [
    :match_id,
    :puuid,
    :champion_name,
    :opponent_champion_name,
    :team_position,
    :patch,
    :ended_at,
    win: false,
    minutes: [],
    deaths: [],
    kills: []
  ]

  @type minute :: %{
          minute: 1..15,
          gold: integer() | nil,
          cs: integer() | nil,
          xp: integer() | nil,
          gold_diff: integer() | nil,
          cs_diff: integer() | nil,
          xp_diff: integer() | nil
        }

  @type death :: %{
          at_ms: non_neg_integer(),
          x: integer() | nil,
          y: integer() | nil,
          killer_champion: String.t() | nil,
          participants: non_neg_integer()
        }

  @type kill :: %{
          at_ms: non_neg_integer(),
          x: integer() | nil,
          y: integer() | nil,
          victim_champion: String.t() | nil
        }

  @type t :: %__MODULE__{
          match_id: String.t(),
          puuid: String.t(),
          champion_name: String.t(),
          opponent_champion_name: String.t(),
          team_position: String.t(),
          patch: String.t() | nil,
          ended_at: DateTime.t() | nil,
          win: boolean(),
          minutes: [minute()],
          deaths: [death()],
          kills: [kill()]
        }
end

defmodule ElixirLolCode.LaneDetails.Analysis do
  @moduledoc """
  Aggregierte Lane-Phase für eine Auswahl (eigener Champion, optional Lane-Gegner).

  - `curves`: pro Kennzahl (`:gold`, `:cs`, `:xp`) 15 Punkte
    `%{minute, avg, games}` – Ø-Diff (1 Nachkommastelle, `nil` ohne Daten) und Anzahl
    Spiele mit Daten in dieser Minute.
  - `deaths_by_minute`: 15 Buckets `%{minute: 0..14, deaths}` (Minute 6 = 6:00–6:59).
  - `deaths`: alle Tode vor 15:00 (mit `match_id`), z. B. für die Minikarte.
  - `gank_share`: Anteil der Tode mit ≥ 2 beteiligten Gegnern in Prozent (`nil` ohne Tode).
  - `tips`: regelbasierte Tipps `%{kind, text}` (siehe `LaneDetails.Core`).
  """
  defstruct games: 0,
            wins: 0,
            curves: %{gold: [], cs: [], xp: []},
            deaths_by_minute: [],
            deaths: [],
            deaths_total: 0,
            ganked_deaths: 0,
            gank_share: nil,
            avg_deaths: nil,
            kills_total: 0,
            tips: []

  @type point :: %{minute: 1..15, avg: float() | nil, games: non_neg_integer()}
  @type tip :: %{kind: atom(), text: String.t()}

  @type t :: %__MODULE__{
          games: non_neg_integer(),
          wins: non_neg_integer(),
          curves: %{gold: [point()], cs: [point()], xp: [point()]},
          deaths_by_minute: [%{minute: 0..14, deaths: non_neg_integer()}],
          deaths: [map()],
          deaths_total: non_neg_integer(),
          ganked_deaths: non_neg_integer(),
          gank_share: float() | nil,
          avg_deaths: float() | nil,
          kills_total: non_neg_integer(),
          tips: [tip()]
        }
end
