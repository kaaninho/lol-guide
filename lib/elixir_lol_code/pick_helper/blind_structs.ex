defmodule ElixirLolCode.PickHelper.Blind.Opponent do
  @moduledoc """
  Ein wahrscheinlicher Lane-Gegner im Blind-Pick (`PickHelper.Blind.opponents/4`).

  - `champion`: Champion-ID (Schreibweise aus der Meta bzw. den eigenen Spielen)
  - `probability`: Chance in Prozent, dass er dein Lane-Gegner ist (alle Gegner zusammen 100)
  - `meta_pick_rate`: Meta-Pickrate in der Rolle (Prozent) oder `nil`
  - `own_games`: so oft warst du in der Rolle gegen ihn
  """
  @enforce_keys [:champion, :probability]
  defstruct [:champion, :probability, :meta_pick_rate, own_games: 0]

  @type t :: %__MODULE__{
          champion: String.t(),
          probability: float(),
          meta_pick_rate: float() | nil,
          own_games: non_neg_integer()
        }
end

defmodule ElixirLolCode.PickHelper.Blind.Duel do
  @moduledoc """
  Ein Kandidat gegen einen wahrscheinlichen Gegner (Teil von `PickHelper.Blind.Pick`).

  - `opponent`, `probability` (Prozent, wie `Blind.Opponent`)
  - `win_rate`: gemischte Matchup-Winrate eigen + Meta (k = 20, Pick-Helfer-Formel), ohne
    Meta-Daten mit 50 % als Ersatz; Mirror = 50 %
  - `own_wins`/`own_games`: eigene Bilanz gegen ihn mit dem Kandidaten in der Rolle
  - `meta_win_rate`/`meta_games`: Meta-Duell oder `nil`/0
  - `data?`: es gibt eigene Spiele oder ein Meta-Duell (sonst reiner Ersatzwert)
  """
  @enforce_keys [:opponent, :probability, :win_rate]
  defstruct [
    :opponent,
    :probability,
    :win_rate,
    :meta_win_rate,
    own_wins: 0,
    own_games: 0,
    meta_games: 0,
    data?: false
  ]

  @type t :: %__MODULE__{
          opponent: String.t(),
          probability: float(),
          win_rate: float(),
          meta_win_rate: float() | nil,
          own_wins: non_neg_integer(),
          own_games: non_neg_integer(),
          meta_games: non_neg_integer(),
          data?: boolean()
        }
end

defmodule ElixirLolCode.PickHelper.Blind.Pick do
  @moduledoc """
  Ein Blind-Pick-Kandidat (`PickHelper.Blind.build/1`), Formeln siehe `PickHelper.Blind`.

  - `champion`, `champion_wins`/`champion_games` (eigene Bilanz in der Rolle)
  - `expected`: erwartete Matchup-Winrate über die Gegner-Verteilung (Prozent)
  - `comfort`: Comfort-Zuschlag des Pick-Helfers (Prozentpunkte)
  - `score`: `expected + comfort`
  - `worst`: schlechtestes wahrscheinliches Duell (`Blind.Duel`, Gegner ≥ 3 %) oder `nil`
  - `spread`: Streuung (Standardabweichung) der Duell-Winraten, gewichtet (Prozentpunkte)
  - `penalty`: Abzug für das schlechteste Duell, `safe` = `score − penalty` (Rang)
  - `coverage`: Anteil der Gegner-Wahrscheinlichkeit mit echten Daten (Prozent)
  - `duels`: alle Duelle, wahrscheinlichster Gegner zuerst
  - `reason`: ein deutscher Satz („Malphite: Ø 53 % gegen die 10 häufigsten …“)
  """
  @enforce_keys [:champion, :expected, :score, :safe]
  defstruct [
    :champion,
    :expected,
    :score,
    :safe,
    :worst,
    :reason,
    comfort: 0.0,
    spread: 0.0,
    penalty: 0.0,
    coverage: 0.0,
    champion_wins: 0,
    champion_games: 0,
    duels: []
  ]

  @type t :: %__MODULE__{
          champion: String.t(),
          expected: float(),
          comfort: float(),
          score: float(),
          safe: float(),
          worst: ElixirLolCode.PickHelper.Blind.Duel.t() | nil,
          spread: float(),
          penalty: float(),
          coverage: float(),
          champion_wins: non_neg_integer(),
          champion_games: non_neg_integer(),
          duels: [ElixirLolCode.PickHelper.Blind.Duel.t()],
          reason: String.t() | nil
        }
end

defmodule ElixirLolCode.PickHelper.Blind.Result do
  @moduledoc """
  Blind-Pick-Hilfe für eine Rolle (`PickHelper.blind/2`), solange der Lane-Gegner unbekannt ist.

  - `role`/`role_source`: Rolle und Herkunft (`:chosen` = vorgegeben, `:main_role`, `nil`)
  - `opponents`: Gegner-Vorhersage (`Blind.Opponent`), wahrscheinlichster zuerst; ohne
    gebannte/gepickte Champions, renormalisiert
  - `picks`: Kandidaten aus dem eigenen Pool, sicherster Blind-Pick zuerst (`safe`)
  - `prediction`: „Wahrscheinlich gegen dich: Ahri 12 %, Yone 9 %, Sylas 8 %“ oder `nil`
  - `focus`/`focus_text`: Bewertung des gehoverten/gewählten Champions und Satz
    („Mit Lux: schlimmster wahrscheinlicher Gegner Kassadin 44 %, Ø 52 %“) oder `nil`
  - `meta?`: es gab Meta-Pickraten für die Verteilung
  """
  defstruct [
    :role,
    :role_source,
    :prediction,
    :focus,
    :focus_text,
    opponents: [],
    picks: [],
    meta?: false
  ]

  @type t :: %__MODULE__{
          role: String.t() | nil,
          role_source: :chosen | :main_role | nil,
          opponents: [ElixirLolCode.PickHelper.Blind.Opponent.t()],
          picks: [ElixirLolCode.PickHelper.Blind.Pick.t()],
          prediction: String.t() | nil,
          focus: ElixirLolCode.PickHelper.Blind.Pick.t() | nil,
          focus_text: String.t() | nil,
          meta?: boolean()
        }
end
