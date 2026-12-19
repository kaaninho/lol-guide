defmodule ElixirLolCode.PickHelper.Pick do
  @moduledoc """
  Ein eigener Champion gegen einen Lane-Gegner, bewertet mit dem kombinierten Score
  (`PickHelper.Core.pick/1`). Enthält alle Bestandteile, damit Anzeigen und Begründungen
  ohne Neurechnung entstehen können.

  - `champion`, `opponent`, `role`
  - `own_wins`/`own_games`: eigene Bilanz GEGEN `opponent` in der Rolle
  - `meta_win_rate`/`meta_games`/`meta_source`: Meta-Duell (Silber/Gold), `nil`/0 ohne Daten
  - `matchup`: `Meta.Blended` – eigene Bilanz gemischt mit der Meta-Winrate (k = 20);
    ohne Meta-Daten die reine eigene Winrate (`value` `nil` ohne beides)
  - `own_weight`/`meta_weight`: Anteile eigene Daten/Meta am Matchup-Wert (0.0..1.0)
  - `champion_wins`/`champion_games`: eigene Bilanz mit dem Champion in der Rolle (alle Gegner)
  - `baseline`: eigene Winrate in der Rolle über alle Champions (Prozent, `nil` ohne Spiele)
  - `comfort`: Comfort-Zuschlag in Prozentpunkten (geschrumpft, gedeckelt)
  - `score`: Endwert in Prozent (Rang-Wert; ohne Meta mit 50 % als Ersatz gemischt)
  - `reasons`: 1–3 kurze deutsche Sätze, wichtigster zuerst (`PickHelper.Reasons`); leer,
    wenn nur `PickHelper.Core.pick/1` gerechnet wurde
  """
  @enforce_keys [:champion, :opponent, :score]
  defstruct [
    :champion,
    :opponent,
    :role,
    :meta_win_rate,
    :meta_source,
    :matchup,
    :baseline,
    :score,
    own_wins: 0,
    own_games: 0,
    meta_games: 0,
    own_weight: 0.0,
    meta_weight: 0.0,
    champion_wins: 0,
    champion_games: 0,
    comfort: 0.0,
    reasons: []
  ]

  @type t :: %__MODULE__{
          champion: String.t(),
          opponent: String.t(),
          role: String.t() | nil,
          own_wins: non_neg_integer(),
          own_games: non_neg_integer(),
          meta_win_rate: float() | nil,
          meta_games: non_neg_integer(),
          meta_source: ElixirLolCode.Meta.Source.t() | nil,
          matchup: ElixirLolCode.Meta.Blended.t(),
          own_weight: float(),
          meta_weight: float(),
          champion_wins: non_neg_integer(),
          champion_games: non_neg_integer(),
          baseline: float() | nil,
          comfort: float(),
          score: float(),
          reasons: [String.t()]
        }
end

defmodule ElixirLolCode.PickHelper.Counter do
  @moduledoc """
  Starker Meta-Konter gegen den Lane-Gegner, den der Spieler (fast) nie spielt
  (`PickHelper.Core.counters/4`).

  - `champion`, `opponent`, `role`
  - `meta_win_rate`/`meta_wins`/`meta_games`/`meta_source`: Meta-Duell (Silber/Gold)
  - `own_wins`/`own_games`: eigene Spiele mit `champion` in der Rolle (alle Gegner)
  - `score`: vorsichtige Meta-Winrate (Richtung 50 % geschrumpft, k = 20) – Rang-Wert
  - `reasons`: kurze deutsche Begründung (`PickHelper.Reasons.for_counter/2`)
  """
  @enforce_keys [:champion, :opponent, :role, :meta_win_rate, :meta_games, :score]
  defstruct [
    :champion,
    :opponent,
    :role,
    :meta_win_rate,
    :meta_source,
    :score,
    meta_wins: 0,
    meta_games: 0,
    own_wins: 0,
    own_games: 0,
    reasons: []
  ]

  @type t :: %__MODULE__{
          champion: String.t(),
          opponent: String.t(),
          role: String.t(),
          meta_win_rate: float(),
          meta_wins: non_neg_integer(),
          meta_games: non_neg_integer(),
          meta_source: ElixirLolCode.Meta.Source.t() | nil,
          own_wins: non_neg_integer(),
          own_games: non_neg_integer(),
          score: float(),
          reasons: [String.t()]
        }
end

defmodule ElixirLolCode.PickHelper.Result do
  @moduledoc """
  Ergebnis des Pick-Helfers gegen einen Lane-Gegner (`PickHelper.Core.build/1`).

  - `opponent`, `role`, `role_source`: `:chosen` (gewählt), `:meta` (häufigste Meta-Rolle
    des Gegners), `:matchups` (häufigste eigene Rolle gegen ihn), `:main_role` (eigene
    Hauptrolle) oder `nil` (unbekannt)
  - `picks`: „Aus deinem Pool“, bester zuerst
  - `counters`: „Starke Konter, die du (fast) nie spielst“, bester zuerst
  - `meta?`: ob es Meta-Duelle gegen den Gegner in der Rolle gibt (sonst nur eigene Daten)
  """
  defstruct [:opponent, :role, :role_source, picks: [], counters: [], meta?: false]

  @type role_source :: :chosen | :meta | :matchups | :main_role | nil

  @type t :: %__MODULE__{
          opponent: String.t() | nil,
          role: String.t() | nil,
          role_source: role_source(),
          picks: [ElixirLolCode.PickHelper.Pick.t()],
          counters: [ElixirLolCode.PickHelper.Counter.t()],
          meta?: boolean()
        }
end
