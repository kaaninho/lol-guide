defmodule ElixirLolCode.EnemyTeam.DamageProfile do
  @moduledoc """
  Schadensprofil eines Champions: Anteile (0.0–1.0) körperlich / magisch / echt am Schaden
  gegen Champions.

  - `source`: `:meta` (Silber/Gold-Meta über `games` Spiele aus `patches`, siehe `Meta`),
    `:matches` (Ø über `games` gespeicherte Spiele aller Teilnehmer),
    `:ddragon` (Schätzung aus Riots Einstufung `info.attack`/`info.magic`, kein echter Schaden)
    oder `:unknown` (keine Daten – zählt nicht zum Teamprofil)
  """
  defstruct [
    :champion_id,
    physical: 0.0,
    magic: 0.0,
    true_damage: 0.0,
    games: 0,
    patches: [],
    source: :unknown
  ]

  @type source :: :meta | :matches | :ddragon | :unknown

  @type t :: %__MODULE__{
          champion_id: String.t() | nil,
          physical: float(),
          magic: float(),
          true_damage: float(),
          games: non_neg_integer(),
          patches: [String.t()],
          source: source()
        }
end

defmodule ElixirLolCode.EnemyTeam.TeamDamage do
  @moduledoc """
  Schadensprofil des Gegnerteams: ungewichteter Ø der Champion-Profile (jeder Gegner zählt
  gleich). `known` = Gegner mit Profil, davon `from_meta` aus den Meta-Daten,
  `from_matches` aus gespeicherten Spielen und `from_ddragon` geschätzt.
  """
  defstruct physical: 0.0,
            magic: 0.0,
            true_damage: 0.0,
            known: 0,
            from_meta: 0,
            from_matches: 0,
            from_ddragon: 0

  @type t :: %__MODULE__{
          physical: float(),
          magic: float(),
          true_damage: float(),
          known: non_neg_integer(),
          from_meta: non_neg_integer(),
          from_matches: non_neg_integer(),
          from_ddragon: non_neg_integer()
        }
end

defmodule ElixirLolCode.EnemyTeam.Live do
  @moduledoc """
  Was die Tab-Taste über einen Gegner zeigt (Live Client Data API) plus Einschätzung.

  - `item_gold`: Summe der Itempreise (Data Dragon, Gesamtpreis)
  - `strength`: Stärke-Wert in Gold-Äquivalent (Formel siehe `EnemyTeam.Core`)
  - `relative`: Abweichung vom Gegner-Ø in Prozent (`+30` = 30 % über Ø) oder `nil`
  - `status`: `:fed` (gefüttert), `:behind` (hinten), `:even` oder `nil` (zu wenige Daten)
  """
  defstruct level: 0,
            kills: 0,
            deaths: 0,
            assists: 0,
            item_gold: 0,
            strength: 0,
            relative: nil,
            status: nil

  @type status :: :fed | :behind | :even | nil

  @type t :: %__MODULE__{
          level: non_neg_integer(),
          kills: non_neg_integer(),
          deaths: non_neg_integer(),
          assists: non_neg_integer(),
          item_gold: non_neg_integer(),
          strength: non_neg_integer(),
          relative: integer() | nil,
          status: status()
        }
end

defmodule ElixirLolCode.EnemyTeam.Enemy do
  @moduledoc """
  Ein Gegner: Schadensprofil, Bedrohungs-Arten (`threats`, z. B. `[:healing, :stealth]`) und
  – nur mit Live-Client-Daten – `live`.
  """
  @enforce_keys [:champion_name, :damage]
  defstruct [:champion_id, :champion_name, :damage, :live, threats: []]

  @type t :: %__MODULE__{
          champion_id: String.t() | nil,
          champion_name: String.t(),
          damage: ElixirLolCode.EnemyTeam.DamageProfile.t(),
          live: ElixirLolCode.EnemyTeam.Live.t() | nil,
          threats: [ElixirLolCode.EnemyTeam.Threat.kind()]
        }
end

defmodule ElixirLolCode.EnemyTeam.Threat do
  @moduledoc """
  Regelbasierte Bedrohung durch das Gegnerteam (Regeln und Konstanten: `EnemyTeam.Core`).

  - `kind`: `:healing` | `:hard_cc` | `:frontline` | `:assassins` | `:stealth`
  - `title`: kurze Überschrift, `detail`: wer und warum, `advice`: was dagegen hilft (deutsch)
  - `champions`: Anzeigenamen der betroffenen Gegner
  """
  @enforce_keys [:kind, :title, :advice]
  defstruct [:kind, :title, :advice, :detail, champions: []]

  @type kind :: :healing | :hard_cc | :frontline | :assassins | :stealth

  @type t :: %__MODULE__{
          kind: kind(),
          title: String.t(),
          advice: String.t(),
          detail: String.t() | nil,
          champions: [String.t()]
        }
end

defmodule ElixirLolCode.EnemyTeam.Report do
  @moduledoc """
  „Gegner-Team auf einen Blick“ für ein laufendes Spiel.

  - `damage`: Schadensprofil des Teams, `enemies`: je Gegner (Reihenfolge wie im Spiel)
  - `threats`: Bedrohungen, `tips`: höchstens drei konkrete Hinweise (deutsch)
  - `live?`: Live-Client-Daten (Items, Level, KDA) flossen ein; `game_time` dann in Sekunden
  - `min_games`: ab so vielen gespeicherten Spielen zählt ein echtes Champion-Profil
  - `meta`: `%{patches: [String.t()], enemies: n}`, wenn Schadensprofile aus den Meta-Daten
    (Silber/Gold) stammen (`patches` = alle beteiligten Patches), sonst `nil`
  """
  defstruct damage: %ElixirLolCode.EnemyTeam.TeamDamage{},
            enemies: [],
            threats: [],
            tips: [],
            live?: false,
            game_time: nil,
            min_games: 0,
            meta: nil

  @type t :: %__MODULE__{
          damage: ElixirLolCode.EnemyTeam.TeamDamage.t(),
          enemies: [ElixirLolCode.EnemyTeam.Enemy.t()],
          threats: [ElixirLolCode.EnemyTeam.Threat.t()],
          tips: [String.t()],
          live?: boolean(),
          game_time: float() | nil,
          min_games: non_neg_integer(),
          meta: term()
        }
end
