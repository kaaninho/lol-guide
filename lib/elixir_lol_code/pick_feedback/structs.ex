defmodule ElixirLolCode.PickFeedback.Snapshot do
  @moduledoc """
  Mitschrift einer Champion-Auswahl im Moment des eigenen Locks (Tabelle `pick_snapshots`).

  Nur Champions und der EIGENE Spieler (`puuid`) – keine Namen oder PUUIDs anderer Spieler.

  - `locked_at`: Zeitpunkt, zu dem RiftLedger den Lock gesehen hat (UTC)
  - `role`: Rolle (`"MIDDLE"` …) oder `nil`, `opponent`: Lane-Gegner (Data-Dragon-ID) oder `nil`
  - `champion`: eigener gelockter Champion (Data-Dragon-ID)
  - `suggestions`: angezeigte Top-Vorschläge (max. 5) nach Score, je
    `%{champion, score, kind}` mit `kind` `:pool | :counter | :blind`
  - `rank`: Platz des gewählten Champions in `suggestions` (1 = Top-Vorschlag) oder `nil`
  - `score`, `kind`: Score und Art des gewählten Vorschlags (`nil` außerhalb der Vorschläge)
  - `ban`: eigener Bann (Data-Dragon-ID) oder `nil`; `ban_suggestions`: die beim Bannen
    angezeigten Bann-Vorschläge (Champion-IDs, beste zuerst, `[]` = unbekannt);
    `ban_rank`: Platz des Banns darin oder `nil`
  """
  @enforce_keys [:puuid, :champion]
  defstruct [
    :id,
    :puuid,
    :locked_at,
    :role,
    :opponent,
    :champion,
    :rank,
    :score,
    :kind,
    :ban,
    :ban_rank,
    suggestions: [],
    ban_suggestions: []
  ]

  @type kind :: :pool | :counter | :blind
  @type suggestion :: %{champion: String.t(), score: float(), kind: kind()}

  @type t :: %__MODULE__{
          id: integer() | nil,
          puuid: String.t(),
          locked_at: DateTime.t() | nil,
          role: String.t() | nil,
          opponent: String.t() | nil,
          champion: String.t(),
          suggestions: [suggestion()],
          rank: pos_integer() | nil,
          score: float() | nil,
          kind: kind() | nil,
          ban: String.t() | nil,
          ban_suggestions: [String.t()],
          ban_rank: pos_integer() | nil
        }
end

defmodule ElixirLolCode.PickFeedback.Tracker do
  @moduledoc """
  Zustand einer laufenden Champion-Auswahl für die Mitschrift (`PickFeedback.Core.track/3`).

  - `ban_shown`: die zuletzt angezeigten Bann-Vorschläge, solange der eigene Bann noch fehlt
  - `ban`: `{champion, ban_suggestions}`, sobald der eigene Bann feststeht
  - `recorded?`: für diesen Lock wurde schon eine Mitschrift ausgelöst
  """
  defstruct ban_shown: [], ban: nil, recorded?: false

  @type t :: %__MODULE__{
          ban_shown: [String.t()],
          ban: {String.t(), [String.t()]} | nil,
          recorded?: boolean()
        }
end

defmodule ElixirLolCode.PickFeedback.Pair do
  @moduledoc """
  Eine Mitschrift mit dem zugeordneten gespielten Spiel (`PickFeedback.Core.match/2`).
  """
  @enforce_keys [:snapshot, :game]
  defstruct [:snapshot, :game]

  @type t :: %__MODULE__{
          snapshot: ElixirLolCode.PickFeedback.Snapshot.t(),
          game: ElixirLolCode.Matches.PlayerGame.t()
        }
end

defmodule ElixirLolCode.PickFeedback.Stat do
  @moduledoc """
  Winrate einer Gruppe: `wins`/`games`, `win_rate` und vorsichtige Winrate `confidence`
  (Wilson-Untergrenze, Prozent), `upper` (Wilson-Obergrenze, Prozent). `enough?` = mindestens
  `min_games` Spiele; sonst zeigt die Oberfläche „noch zu wenige Spiele (N/min)“.
  """
  defstruct wins: 0,
            games: 0,
            win_rate: nil,
            confidence: nil,
            upper: nil,
            min_games: 0,
            enough?: false

  @type t :: %__MODULE__{
          wins: non_neg_integer(),
          games: non_neg_integer(),
          win_rate: float() | nil,
          confidence: float() | nil,
          upper: float() | nil,
          min_games: non_neg_integer(),
          enough?: boolean()
        }
end

defmodule ElixirLolCode.PickFeedback.Report do
  @moduledoc """
  Auswertung „Wie gut ist der Picker?“ (`PickFeedback.Core.evaluate/1`).

  - `snapshots`: Anzahl Mitschriften, `games`: davon zugeordnete Spiele ohne Remake
  - `groups`: `[%{key, label, stat}]` – `:top1` (Top-Vorschlag gefolgt), `:top3` (einer der
    Top 3), `:own` (eigener Pick außerhalb der Vorschläge)
  - `by_kind`: `[%{kind, label, stat}]` – gefolgte Vorschläge je Art (Pool/Konter/Blind)
  - `by_opponent`: `[%{known?, label, followed, own}]` – mit/ohne bekannten Lane-Gegner
  - `calibration`: `[%{key, label, games, predicted, stat}]` je Score-Bucket (gefolgte
    Vorschläge), `predicted` = Ø Score; `verdict`: `:optimistic | :pessimistic | :fair |
    :too_few` (Ø Score außerhalb des 95-%-Intervalls der echten Winrate)
  - `bans`: `%{total, recommended}` – eigene Banns mit bekannten Vorschlägen, davon empfohlen
  - `summary`: Kurzfazit-Teile `[%{tone, text}]` (wie `Insights.Summary`)
  """
  defstruct snapshots: 0,
            games: 0,
            groups: [],
            by_kind: [],
            by_opponent: [],
            calibration: [],
            verdict: :too_few,
            predicted: nil,
            actual: nil,
            bans: %{total: 0, recommended: 0},
            summary: []

  @type t :: %__MODULE__{
          snapshots: non_neg_integer(),
          games: non_neg_integer(),
          groups: [map()],
          by_kind: [map()],
          by_opponent: [map()],
          calibration: [map()],
          verdict: :optimistic | :pessimistic | :fair | :too_few,
          predicted: float() | nil,
          actual: ElixirLolCode.PickFeedback.Stat.t() | nil,
          bans: %{total: non_neg_integer(), recommended: non_neg_integer()},
          summary: [%{tone: :positive | :negative | :neutral, text: String.t()}]
        }
end
