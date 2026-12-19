defmodule ElixirLolCode.Dashboard.Form do
  @moduledoc """
  „Deine Form“ auf der Übersichtsseite (`Dashboard.Core.form/1`), ohne Remakes.

  - `recent_games`/`recent_wins`/`recent_win_rate`: die letzten (bis zu) 20 Solo/Duo-Spiele,
    Winrate in Prozent mit einer Nachkommastelle oder `nil` ohne Spiele
  - `streak`: aktuelle Serie `%{kind: :win | :loss, count: pos_integer()}` oder `nil`
  - `last_game`: das jüngste Spiel (`champion` = Data-Dragon-ID, `opponent` = Lane-Gegner
    oder `nil`) oder `nil`
  - `total_games`: alle gespeicherten Spiele
  """
  defstruct recent_games: 0,
            recent_wins: 0,
            recent_win_rate: nil,
            streak: nil,
            last_game: nil,
            total_games: 0

  @type streak :: %{kind: :win | :loss, count: pos_integer()}
  @type last_game :: %{
          champion: String.t() | nil,
          opponent: String.t() | nil,
          win: boolean(),
          kills: non_neg_integer(),
          deaths: non_neg_integer(),
          assists: non_neg_integer(),
          ended_at: DateTime.t() | nil
        }

  @type t :: %__MODULE__{
          recent_games: non_neg_integer(),
          recent_wins: non_neg_integer(),
          recent_win_rate: float() | nil,
          streak: streak() | nil,
          last_game: last_game() | nil,
          total_games: non_neg_integer()
        }
end

defmodule ElixirLolCode.Dashboard.ChampionRow do
  @moduledoc """
  Ein eigener Mid/Top-Champion in der Kachel „Deine Champions im Patch“.

  - `champion`: Data-Dragon-ID, `role`: meistgespielte Rolle damit (`"MIDDLE"`/`"TOP"`)
  - `games`/`wins`/`win_rate`: eigene Spiele (Prozent, eine Nachkommastelle)
  - `meta`: `Meta.ChampionView` (Silber/Gold) oder `nil` ohne Meta-Daten
  - `strength`: `:strong | :average | :weak` laut Meta oder `nil` (keine/zu wenige Daten)
  """
  @enforce_keys [:champion, :role]
  defstruct [:champion, :role, :meta, :strength, games: 0, wins: 0, win_rate: 0.0]

  @type t :: %__MODULE__{
          champion: String.t(),
          role: String.t(),
          games: non_neg_integer(),
          wins: non_neg_integer(),
          win_rate: float(),
          meta: ElixirLolCode.Meta.ChampionView.t() | nil,
          strength: :strong | :average | :weak | nil
        }
end

defmodule ElixirLolCode.Dashboard.Hint do
  @moduledoc """
  Wichtigster Hinweis aus den Erkenntnissen (`Dashboard.Core.top_hint/1`).
  `kind`: `:tilt | :session | :champion | :matchup`, `score`: Abstand zur eigenen
  Gesamt-Winrate in Prozentpunkten (größer = auffälliger).
  """
  @enforce_keys [:kind, :text]
  defstruct [:kind, :text, score: 0.0]

  @type t :: %__MODULE__{
          kind: :tilt | :session | :champion | :matchup,
          text: String.t(),
          score: float()
        }
end

defmodule ElixirLolCode.Dashboard.Live do
  @moduledoc """
  Zustand der Kachel „Live-Game“ (aus der Live Client Data API auf DIESEM PC).

  - `state`: `:checking` (noch nicht abgefragt), `:not_in_game` (kein Spiel oder der Client
    antwortet nicht), `:other_player` (am PC spielt jemand anderes, `other_riot_id`),
    `:in_game` (der Standardspieler spielt)
  - `champion`/`opponent`: Data-Dragon-IDs (Gegner `nil`, wenn nicht bestimmbar),
    `opponent_basis`: `:position` (gleiche Rolle laut Client) oder `:history`
    (häufigster Lane-Gegner aus der eigenen Historie unter den Gegnern)
  - `advice`: `ItemAdvice.Advice` oder `nil`
  """
  defstruct state: :checking,
            other_riot_id: nil,
            champion: nil,
            champion_name: nil,
            opponent: nil,
            opponent_name: nil,
            opponent_basis: nil,
            position: nil,
            game_time: 0.0,
            level: 0,
            kills: 0,
            deaths: 0,
            assists: 0,
            advice: nil

  @type state :: :checking | :not_in_game | :other_player | :in_game

  @type t :: %__MODULE__{
          state: state(),
          other_riot_id: String.t() | nil,
          champion: String.t() | nil,
          champion_name: String.t() | nil,
          opponent: String.t() | nil,
          opponent_name: String.t() | nil,
          opponent_basis: :position | :history | nil,
          position: String.t() | nil,
          game_time: float(),
          level: non_neg_integer(),
          kills: non_neg_integer(),
          deaths: non_neg_integer(),
          assists: non_neg_integer(),
          advice: ElixirLolCode.ItemAdvice.Advice.t() | nil
        }
end
