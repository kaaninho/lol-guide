defmodule ElixirLolCode.Meta.Source do
  @moduledoc """
  Woraus ein Meta-Wert stammt (für die Anzeige „Meta (Silber/Gold, Patch 16.24): … aus
  1.234 Spielen“).

  - `patches`: gezählte Patches, aktueller zuerst (`[aktueller]` oder `[aktueller, voriger]`)
  - `tiers`: gezählte Ligen (`["SILVER", "GOLD"]`)
  - `games`: Spiele des betrachteten Objekts in diesen Patches/Ligen
  - `min_games`: Mindestzahl für dieses Objekt; `low_sample?` = `games < min_games`
  """
  @enforce_keys [:patches, :tiers, :games, :min_games]
  defstruct [:patches, :tiers, :games, :min_games, low_sample?: false]

  @type t :: %__MODULE__{
          patches: [String.t()],
          tiers: [String.t()],
          games: non_neg_integer(),
          min_games: pos_integer(),
          low_sample?: boolean()
        }
end

defmodule ElixirLolCode.Meta.ChampionView do
  @moduledoc """
  Meta-Werte eines Champions in einer Rolle (Silber/Gold, Patch-Auswahl siehe `source`).

  Prozentwerte 0..100 mit einer Nachkommastelle (wie `Insights.Row`):
  - `win_rate`, `pick_rate` (Anteil der Spiele im Patch, in denen der Champion in dieser
    Rolle gespielt wurde), `role_share` (Anteil dieser Rolle an allen Spielen des Champions)
  - `kda` = (K + A) / max(T, 1) über alle Spiele, `avg_*` je Spiel
  - Schadensanteile als Anteil 0.0..1.0 (summieren sich zu 1.0)
  - `strength`: `:strong` (Winrate ≥ 52 %), `:weak` (≤ 48 %), `:average` oder `nil`
    (zu wenige Spiele)
  """
  @enforce_keys [:champion, :role, :source]
  defstruct [
    :champion,
    :role,
    :source,
    :win_rate,
    :pick_rate,
    :role_share,
    :kda,
    :avg_kills,
    :avg_deaths,
    :avg_assists,
    :strength,
    games: 0,
    wins: 0,
    physical: 0.0,
    magic: 0.0,
    true_damage: 0.0
  ]

  @type t :: %__MODULE__{
          champion: String.t(),
          role: String.t(),
          source: ElixirLolCode.Meta.Source.t(),
          games: non_neg_integer(),
          wins: non_neg_integer(),
          win_rate: float() | nil,
          pick_rate: float() | nil,
          role_share: float() | nil,
          kda: float() | nil,
          avg_kills: float() | nil,
          avg_deaths: float() | nil,
          avg_assists: float() | nil,
          physical: float(),
          magic: float(),
          true_damage: float(),
          strength: :strong | :weak | :average | nil
        }
end

defmodule ElixirLolCode.Meta.MatchupView do
  @moduledoc """
  Meta-Werte eines Lane-Duells `champion` gegen `opponent` in `role`.

  `win_rate` in Prozent (0..100, eine Nachkommastelle). Ø-Diffs „Champion minus Gegner“
  je Minute (`gold`/`cs`/`xp` → `%{at_10, at_15}`), `nil` ohne Timeline-Spiele;
  `timeline_games` = `%{at_10, at_15}` Spiele mit Timeline bis zu dieser Minute.
  """
  @enforce_keys [:champion, :role, :opponent, :source]
  defstruct [
    :champion,
    :role,
    :opponent,
    :source,
    :win_rate,
    games: 0,
    wins: 0,
    gold: %{at_10: nil, at_15: nil},
    cs: %{at_10: nil, at_15: nil},
    xp: %{at_10: nil, at_15: nil},
    timeline_games: %{at_10: 0, at_15: 0}
  ]

  @type at :: %{at_10: float() | nil, at_15: float() | nil}

  @type t :: %__MODULE__{
          champion: String.t(),
          role: String.t(),
          opponent: String.t(),
          source: ElixirLolCode.Meta.Source.t(),
          games: non_neg_integer(),
          wins: non_neg_integer(),
          win_rate: float() | nil,
          gold: at(),
          cs: at(),
          xp: at(),
          timeline_games: %{at_10: non_neg_integer(), at_15: non_neg_integer()}
        }
end

defmodule ElixirLolCode.Meta.BuildRow do
  @moduledoc """
  Eine Meta-Build-Zeile. `key` hat dasselbe Format wie die Keys in `Builds.Analysis`
  (damit eigene und Meta-Zeilen direkt vergleichbar sind):

  | kind | key |
  |---|---|
  | `:core` | `[item_id, item_id, item_id]` |
  | `:first_item` | `item_id` |
  | `:keystone` | `perk_id` |
  | `:spells` | `[spell_id, spell_id]` aufsteigend |
  | `:skill_order` | `["Q", "E", "W"]` |

  `win_rate` und `share` (Anteil an allen Spielen dieser `kind`) in Prozent;
  `low_sample` unter `Meta.Read.Core.min_row_games/0` Spielen.
  """
  @enforce_keys [:kind, :key]
  defstruct [:kind, :key, :win_rate, :share, games: 0, wins: 0, low_sample: true]

  @type t :: %__MODULE__{
          kind: ElixirLolCode.Meta.BuildStat.kind(),
          key: term(),
          games: non_neg_integer(),
          wins: non_neg_integer(),
          win_rate: float() | nil,
          share: float() | nil,
          low_sample: boolean()
        }
end

defmodule ElixirLolCode.Meta.BuildsView do
  @moduledoc """
  Meta-Builds eines Champions in einer Rolle.

  - `rows`: je `kind` (`:core`, `:first_item`, `:keystone`, `:spells`, `:skill_order`) die
    Zeilen gegen alle Gegner, häufigste zuerst; `source` dazu.
  - `opponent`/`vs_opponent`: nur mit Gegner – `:core` und `:keystone` gegen genau diesen
    Lane-Gegner (`opponent_source`), sonst `%{}` bzw. `nil`.
  """
  @enforce_keys [:champion, :role, :source]
  defstruct [
    :champion,
    :role,
    :source,
    :opponent,
    :opponent_source,
    rows: %{},
    vs_opponent: %{}
  ]

  @type rows :: %{
          optional(ElixirLolCode.Meta.BuildStat.kind()) => [ElixirLolCode.Meta.BuildRow.t()]
        }

  @type t :: %__MODULE__{
          champion: String.t(),
          role: String.t(),
          source: ElixirLolCode.Meta.Source.t(),
          opponent: String.t() | nil,
          opponent_source: ElixirLolCode.Meta.Source.t() | nil,
          rows: rows(),
          vs_opponent: rows()
        }
end

defmodule ElixirLolCode.Meta.DamageShare do
  @moduledoc """
  Meta-Schadensprofil eines Champions über alle Rollen: Anteile 0.0..1.0 (summieren sich
  zu 1.0) aus `games` Spielen in `patches` (Silber/Gold).
  """
  @enforce_keys [:champion]
  defstruct [:champion, physical: 0.0, magic: 0.0, true_damage: 0.0, games: 0, patches: []]

  @type t :: %__MODULE__{
          champion: String.t(),
          physical: float(),
          magic: float(),
          true_damage: float(),
          games: non_neg_integer(),
          patches: [String.t()]
        }
end

defmodule ElixirLolCode.Meta.Blended do
  @moduledoc """
  Eigener Wert gemischt mit dem Meta-Wert (`Meta.Blend.Core`).

  - `value`: gemischter Wert (`nil`, wenn beide fehlen)
  - `own`/`own_games`: eigener Wert und Anzahl eigener Spiele (Wert `nil` ohne Spiele)
  - `meta`/`meta_games`: Meta-Wert und Spielzahl (`nil` ohne Meta-Daten)
  - `own_weight`: Anteil der eigenen Daten am gemischten Wert (0.0..1.0)

  Bei Winrates sind alle Werte Prozent (0..100), bei Diffs die Einheit des Diffs.
  """
  defstruct [:value, :own, :meta, own_games: 0, meta_games: 0, own_weight: 0.0]

  @type t :: %__MODULE__{
          value: float() | nil,
          own: float() | nil,
          meta: float() | nil,
          own_games: non_neg_integer(),
          meta_games: non_neg_integer(),
          own_weight: float()
        }
end
