defmodule ElixirLolCode.ChampSelect.Session do
  @moduledoc """
  Champion-Auswahl aus Sicht des lokalen Spielers (`ChampSelect.Core.session/2`).

  Champions sind Data-Dragon-IDs (`"Ahri"`); unbekannte numerische IDs fallen weg.
  Namen von Mit- und Gegenspielern werden bewusst NICHT übernommen.

  - `phase`: `:planning | :ban_pick | :finalization | :other`
  - `role`: zugewiesene Position als `teamPosition` (`"MIDDLE"` …) oder `nil` (z. B. Blind Pick)
  - `my_champion`: gewählter bzw. gehoverter Champion, `locked?`: Pick abgeschlossen
  - `my_action`: `:ban | :pick`, wenn der Spieler gerade dran ist, sonst `nil`
  - `allies`: Mitspieler ohne den Spieler – `%{champion, intent, role}` (`intent` = Hover)
  - `enemies`: gepickte Gegner-Champions `%{champion, role}` (`role` meist `nil`)
  - `bans`: alle gebannten Champions (beide Teams)
  """
  defstruct [
    :role,
    :my_champion,
    :my_action,
    phase: :other,
    locked?: false,
    allies: [],
    enemies: [],
    bans: []
  ]

  @type ally :: %{champion: String.t() | nil, intent: String.t() | nil, role: String.t() | nil}
  @type enemy :: %{champion: String.t(), role: String.t() | nil}

  @type t :: %__MODULE__{
          phase: :planning | :ban_pick | :finalization | :other,
          role: String.t() | nil,
          my_champion: String.t() | nil,
          locked?: boolean(),
          my_action: :ban | :pick | nil,
          allies: [ally()],
          enemies: [enemy()],
          bans: [String.t()]
        }
end

defmodule ElixirLolCode.ChampSelect.Suggestion do
  @moduledoc """
  Ein Pick- oder Ban-Vorschlag (`ChampSelect.Core.picks/1`, `bans/1`).

  - `champion`: Data-Dragon-ID des vorgeschlagenen Champions
  - `win_rate`: `Meta.Blended` – eigene Bilanz gemischt mit der Meta (Prozent; bei Bans
    die Winrate des SPIELERS gegen diesen Champion)
  - `basis`: `:matchup` (gegen `opponent`) oder `:champion` (allgemein in der Rolle)
  - `meta_source`: `Meta.Source` des Meta-Werts oder `nil` ohne Meta-Daten
  - `pool_games`: eigene Spiele mit dem Champion in der Rolle (nur Picks, sonst 0)
  - `score`: Rang-Wert (Picks absteigend, Bans aufsteigend), siehe `ChampSelect.Core`
  - `reason`: kurze Begründung auf Deutsch
  """
  @enforce_keys [:champion, :win_rate, :basis]
  defstruct [
    :champion,
    :win_rate,
    :basis,
    :opponent,
    :meta_source,
    :score,
    :reason,
    pool_games: 0
  ]

  @type t :: %__MODULE__{
          champion: String.t(),
          win_rate: ElixirLolCode.Meta.Blended.t(),
          basis: :matchup | :champion,
          opponent: String.t() | nil,
          meta_source: ElixirLolCode.Meta.Source.t() | nil,
          pool_games: non_neg_integer(),
          score: float(),
          reason: String.t()
        }
end

defmodule ElixirLolCode.ChampSelect.Advice do
  @moduledoc """
  Hilfe für eine Champion-Auswahl (`ChampSelect.suggestions/2`).

  - `role`/`role_source`: Rolle und Herkunft (`:assigned` aus der Session, `:main_role` =
    Hauptrolle aus den eigenen Spielen, `nil` unbekannt)
  - `opponent`/`opponent_basis`: Lane-Gegner, falls schon gepickt (`:position` laut Session,
    `:meta_role` = einziger Gegner, dessen Meta-Hauptrolle die eigene Rolle ist)
  - `picks`, `bans`: Vorschläge, beste zuerst
  - `names`: `%{id => Anzeigename}` für die Anzeige
  """
  defstruct [
    :role,
    :role_source,
    :opponent,
    :opponent_basis,
    picks: [],
    bans: [],
    names: %{}
  ]

  @type t :: %__MODULE__{
          role: String.t() | nil,
          role_source: :assigned | :main_role | nil,
          opponent: String.t() | nil,
          opponent_basis: :position | :meta_role | nil,
          picks: [ElixirLolCode.ChampSelect.Suggestion.t()],
          bans: [ElixirLolCode.ChampSelect.Suggestion.t()],
          names: %{optional(String.t()) => String.t()}
        }
end
