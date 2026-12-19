defmodule ElixirLolCode.Meta.ChampionStat do
  @moduledoc """
  Aufsummierte Meta-Statistik eines Champions in einer Rolle, je `{patch, tier}`.

  Alle Zähler sind SUMMEN über die gezählten Spiele (Ingest addiert, `Meta.Core`
  summiert über Patches/Ligen). Durchschnitte bildet erst der Leser:
  `wins / games`, `kills / games`, `physical_share / games` usw.

  - `patch`: `"16.24"` (Major.Minor aus `gameVersion`), `tier`: `"SILVER"` | `"GOLD"`.
    Nach `Meta.Core.sum_*` über mehrere Patches/Ligen sind beide `nil`.
  - `champion`: Data-Dragon-ID wie im Roh-Match (`championName`, z. B. `"MonkeyKing"`).
  - `role`: `teamPosition` aus dem Roh-Match: `"TOP" | "JUNGLE" | "MIDDLE" | "BOTTOM" | "UTILITY"`.
  - `*_share`: Summe der Schadensanteile (0.0..1.0) an Champions je Spiel
    (physisch/magisch/echt; pro Spiel addieren sie sich zu 1.0, Spiele ohne Schaden zählen 0).
  """
  @enforce_keys [:patch, :tier, :champion, :role]
  defstruct [
    :patch,
    :tier,
    :champion,
    :role,
    games: 0,
    wins: 0,
    kills: 0,
    deaths: 0,
    assists: 0,
    physical_share: 0.0,
    magic_share: 0.0,
    true_share: 0.0
  ]

  @type t :: %__MODULE__{
          patch: String.t() | nil,
          tier: String.t() | nil,
          champion: String.t(),
          role: String.t(),
          games: non_neg_integer(),
          wins: non_neg_integer(),
          kills: non_neg_integer(),
          deaths: non_neg_integer(),
          assists: non_neg_integer(),
          physical_share: float(),
          magic_share: float(),
          true_share: float()
        }
end

defmodule ElixirLolCode.Meta.MatchupStat do
  @moduledoc """
  Aufsummierte Meta-Statistik eines Lane-Duells: `champion` (in `role`) gegen den
  gegnerischen Champion `opponent` auf DERSELBEN `teamPosition`, je `{patch, tier}`.

  `games`/`wins` zählen alle Spiele. Die `*_diff_*`-Felder sind Summen „Champion minus
  Gegner“ bei Minute 10 bzw. 15 und zählen nur Spiele mit Timeline, die bis zu dieser
  Minute reicht: Durchschnitt = `gold_diff_10 / timeline_games_10` usw.
  Jedes Spiel erzeugt beide Blickrichtungen (A gegen B und B gegen A).
  """
  @enforce_keys [:patch, :tier, :champion, :role, :opponent]
  defstruct [
    :patch,
    :tier,
    :champion,
    :role,
    :opponent,
    games: 0,
    wins: 0,
    timeline_games_10: 0,
    timeline_games_15: 0,
    gold_diff_10: 0,
    gold_diff_15: 0,
    cs_diff_10: 0,
    cs_diff_15: 0,
    xp_diff_10: 0,
    xp_diff_15: 0
  ]

  @type t :: %__MODULE__{
          patch: String.t() | nil,
          tier: String.t() | nil,
          champion: String.t(),
          role: String.t(),
          opponent: String.t(),
          games: non_neg_integer(),
          wins: non_neg_integer(),
          timeline_games_10: non_neg_integer(),
          timeline_games_15: non_neg_integer(),
          gold_diff_10: integer(),
          gold_diff_15: integer(),
          cs_diff_10: integer(),
          cs_diff_15: integer(),
          xp_diff_10: integer(),
          xp_diff_15: integer()
        }
end

defmodule ElixirLolCode.Meta.BuildStat do
  @moduledoc """
  Aufsummierte Häufigkeit/Winrate einer Build-Entscheidung, je `{patch, tier}`.

  `kind` und das Format von `key`:

  | kind | key | Beispiel |
  |---|---|---|
  | `:core` | die ersten bis zu 3 FERTIGEN Items in Kaufreihenfolge, IDs mit `-` | `"3153-6673-3031"` |
  | `:first_item` | erstes fertiges Item | `"3153"` |
  | `:keystone` | Perk-ID des Keystones | `"8010"` |
  | `:spells` | beide Beschwörerzauber-IDs aufsteigend, mit `-` | `"4-14"` |
  | `:skill_order` | Maximier-Reihenfolge der Grundfähigkeiten | `"Q>E>W"` |

  „Fertiges Item“ wie in `Builds.Core` (baut in nichts weiter, kein Verbrauchsgut usw.).

  `opponent`: `""` = gegen alle; sonst der gegnerische Lane-Champion. Matchup-spezifische
  Zeilen gibt es nur für `:core` und `:keystone`.
  """
  @kinds [:core, :first_item, :keystone, :spells, :skill_order]

  @enforce_keys [:patch, :tier, :champion, :role, :kind, :key]
  defstruct [:patch, :tier, :champion, :role, :kind, :key, opponent: "", games: 0, wins: 0]

  @type kind :: :core | :first_item | :keystone | :spells | :skill_order

  @type t :: %__MODULE__{
          patch: String.t() | nil,
          tier: String.t() | nil,
          champion: String.t(),
          role: String.t(),
          kind: kind(),
          key: String.t(),
          opponent: String.t(),
          games: non_neg_integer(),
          wins: non_neg_integer()
        }

  @doc "Alle gültigen `kind`-Werte."
  @spec kinds() :: [kind()]
  def kinds, do: @kinds
end

defmodule ElixirLolCode.Meta.Increment do
  @moduledoc """
  Was EIN ausgewertetes Spiel zu den Meta-Daten beiträgt (Ergebnis der Auswertung,
  Eingabe für `Ports.MetaStore.ingest/1`). Die Zeilen tragen bereits `patch`/`tier` des
  Spiels und Zähler-Deltas (typisch `games: 1`, `wins: 0 | 1`).
  """
  @enforce_keys [:match_id, :patch, :tier]
  defstruct [:match_id, :patch, :tier, champion_stats: [], matchups: [], builds: []]

  @type t :: %__MODULE__{
          match_id: String.t(),
          patch: String.t(),
          tier: String.t(),
          champion_stats: [ElixirLolCode.Meta.ChampionStat.t()],
          matchups: [ElixirLolCode.Meta.MatchupStat.t()],
          builds: [ElixirLolCode.Meta.BuildStat.t()]
        }
end
