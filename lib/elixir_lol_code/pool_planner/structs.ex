defmodule ElixirLolCode.PoolPlanner.Opponent do
  @moduledoc """
  Ein häufiger Lane-Gegner der Rolle im Pool-Planer.

  - `champion`: Champion-ID (Schreibweise aus Meta-Store bzw. eigenen Spielen)
  - `own_games`: eigene Spiele gegen ihn in der Rolle
  - `pick_rate`: Meta-Pickrate in der Rolle (Prozent, zählt beide Teams) oder `nil`
  - `frequency`: geschätzte Begegnungshäufigkeit in Prozent (eigene gemischt mit Meta)
  - `weight`: Anteil an der Abdeckung (0..1, alle Gegner zusammen 1)
  """
  @enforce_keys [:champion]
  defstruct [:champion, :pick_rate, own_games: 0, frequency: 0.0, weight: 0.0]

  @type t :: %__MODULE__{
          champion: String.t(),
          own_games: non_neg_integer(),
          pick_rate: float() | nil,
          frequency: float(),
          weight: float()
        }
end

defmodule ElixirLolCode.PoolPlanner.Cell do
  @moduledoc """
  Ein Feld der Matrix „Wer deckt wen ab“: `champion` gegen `opponent`.

  `score` = Score des Pick-Helfers (`PickHelper.Core.pick/1`: eigene Bilanz gegen den
  Gegner gemischt mit dem Meta-Duell, plus Comfort) oder `nil`, wenn weder eigene Spiele
  noch ein Meta-Duell mit genug Spielen vorliegen (zählt dann nie als abgedeckt).
  """
  @enforce_keys [:champion, :opponent]
  defstruct [
    :champion,
    :opponent,
    :score,
    :meta_win_rate,
    own_wins: 0,
    own_games: 0,
    meta_games: 0
  ]

  @type t :: %__MODULE__{
          champion: String.t(),
          opponent: String.t(),
          score: float() | nil,
          own_wins: non_neg_integer(),
          own_games: non_neg_integer(),
          meta_win_rate: float() | nil,
          meta_games: non_neg_integer()
        }
end

defmodule ElixirLolCode.PoolPlanner.Candidate do
  @moduledoc """
  Ein Kandidat für den Pool: `kind` `:pool` (≥ 3 eigene Spiele in der Rolle) oder `:new`
  (Meta-Kandidat, den du kaum gespielt hast). `cells` = Feld je Gegner (Schlüssel: Gegner in
  Kleinbuchstaben), `coverage` (Prozent) und `average` (Ø Score) gelten für ihn allein.
  """
  @enforce_keys [:champion, :kind]
  defstruct [
    :champion,
    :kind,
    :average,
    own_games: 0,
    own_wins: 0,
    coverage: 0.0,
    cells: %{}
  ]

  @type t :: %__MODULE__{
          champion: String.t(),
          kind: :pool | :new,
          own_games: non_neg_integer(),
          own_wins: non_neg_integer(),
          coverage: float(),
          average: float() | nil,
          cells: %{optional(String.t()) => ElixirLolCode.PoolPlanner.Cell.t()}
        }
end

defmodule ElixirLolCode.PoolPlanner.Combo do
  @moduledoc """
  Eine Kombination aus 2–3 Champions.

  - `champions`: Champion-IDs (Pool zuerst, dann der neue)
  - `new`: der neue Champion (`nil` = nur aus dem Pool)
  - `coverage`: gewichteter Anteil der Gegner (Prozent), gegen die mindestens ein Champion
    der Kombi die Schwelle schafft
  - `average`: Ø bester Score je Gegner (gewichtet, nur Gegner mit Daten) oder `nil`
  - `best`: `%{gegner_key => champion}` – wer den Gegner am besten spielt (nur bekannte)
  - `gaps`: Gegner (IDs, häufigste zuerst), gegen die keiner die Schwelle schafft
  - `gain`/`closes`: nur bei Lern-Vorschlägen – Abdeckungs-Gewinn in Prozentpunkten
    gegenüber der besten Pool-Kombi und die Lücken, die dabei geschlossen werden
  """
  @enforce_keys [:champions]
  defstruct [
    :champions,
    :new,
    :average,
    coverage: 0.0,
    best: %{},
    gaps: [],
    gain: nil,
    closes: []
  ]

  @type t :: %__MODULE__{
          champions: [String.t()],
          new: String.t() | nil,
          coverage: float(),
          average: float() | nil,
          best: %{optional(String.t()) => String.t()},
          gaps: [String.t()],
          gain: float() | nil,
          closes: [String.t()]
        }
end

defmodule ElixirLolCode.PoolPlanner.Plan do
  @moduledoc """
  Ergebnis des Pool-Planers für eine Rolle (`PoolPlanner.Core.plan/1`).

  - `role`, `role_source` (`:chosen` = globaler Filter, `:main_role` = Hauptrolle)
  - `opponents`: häufige Gegner, häufigste zuerst
  - `candidates`: Pool-Champions, dann neue Kandidaten
  - `pool_combos`/`new_combos`: `%{2 => [Combo], 3 => [Combo]}` – beste Kombis nur aus dem
    Pool bzw. mit genau einem neuen Champion
  - `learn`: welcher neue Champion die meisten Lücken schließt (bester zuerst)
  - `threshold`: Schwelle in Prozent, `meta_games`: gezählte Meta-Spiele der Rolle
  - `hints`: ehrliche Hinweise bei dünnen Daten, `thin?`: Daten sind dünn
  """
  defstruct [
    :role,
    :role_source,
    threshold: 50.0,
    meta_games: 0,
    opponents: [],
    candidates: [],
    pool_combos: %{2 => [], 3 => []},
    new_combos: %{2 => [], 3 => []},
    learn: [],
    hints: [],
    thin?: false
  ]

  @type t :: %__MODULE__{
          role: String.t() | nil,
          role_source: :chosen | :main_role | nil,
          threshold: float(),
          meta_games: non_neg_integer(),
          opponents: [ElixirLolCode.PoolPlanner.Opponent.t()],
          candidates: [ElixirLolCode.PoolPlanner.Candidate.t()],
          pool_combos: %{optional(pos_integer()) => [ElixirLolCode.PoolPlanner.Combo.t()]},
          new_combos: %{optional(pos_integer()) => [ElixirLolCode.PoolPlanner.Combo.t()]},
          learn: [ElixirLolCode.PoolPlanner.Combo.t()],
          hints: [String.t()],
          thin?: boolean()
        }
end
