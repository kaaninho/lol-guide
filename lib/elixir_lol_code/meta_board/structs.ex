defmodule ElixirLolCode.MetaBoard.TierRow do
  @moduledoc """
  Eine Zeile der Meta-Tierliste (bzw. die Kennzahlen eines Champions im Detail).

  - `win_rate`, `confidence`, `pick_rate`: Prozent 0..100 (1 Nachkommastelle);
    `confidence` = Wilson-Untergrenze (95 %); `pick_rate` = Spiele des Champions in der
    Rolle ÷ gezählte Spiele im Zeitraum (Mirror-Matchups zählen doppelt).
  - `kills`/`deaths`/`assists`: Ø je Spiel, `kda` = (K + A) ÷ max(D, 1).
  - `damage`: Ø Schadensanteile in Prozent `%{physical, magic, true}`.
  - `low_sample`: weniger als die Mindestzahl Spiele der Tierliste.
  - `in_pool`: Champion gehört zum eigenen Pool (Mid/Top).
  """
  @enforce_keys [:champion, :label]
  defstruct [
    :champion,
    :label,
    :role,
    games: 0,
    wins: 0,
    losses: 0,
    win_rate: 0.0,
    confidence: 0.0,
    pick_rate: nil,
    kills: nil,
    deaths: nil,
    assists: nil,
    kda: nil,
    damage: %{physical: nil, magic: nil, true: nil},
    low_sample: true,
    in_pool: false
  ]

  @type t :: %__MODULE__{
          champion: String.t(),
          label: String.t(),
          role: String.t() | nil,
          games: non_neg_integer(),
          wins: non_neg_integer(),
          losses: non_neg_integer(),
          win_rate: float(),
          confidence: float(),
          pick_rate: float() | nil,
          kills: float() | nil,
          deaths: float() | nil,
          assists: float() | nil,
          kda: float() | nil,
          damage: %{physical: float() | nil, magic: float() | nil, true: float() | nil},
          low_sample: boolean(),
          in_pool: boolean()
        }
end

defmodule ElixirLolCode.MetaBoard.TierList do
  @moduledoc """
  Meta-Tierliste einer Rolle.

  - `tiers`: gezählte Ligen (`["SILVER", "GOLD"]` …), `patches`: gezählte Patches
    (aktueller zuerst; der vorige kommt bei zu wenig Daten dazu).
  - `counted_games`: gezählte Spiele in `patches` × `tiers` (Nenner der Pick-Rate).
  - `rows`: Champions mit mindestens `min_games` Spielen, sortiert nach `sort`.
  - `low_sample_rows`: Champions darunter (gleiche Sortierung), nur zur optionalen Anzeige.
  """
  defstruct role: "MIDDLE",
            tiers: [],
            patches: [],
            counted_games: 0,
            min_games: 0,
            sort: :confidence,
            only_pool: false,
            rows: [],
            low_sample_rows: []

  @type sort :: :confidence | :win_rate | :games | :pick_rate

  @type t :: %__MODULE__{
          role: String.t(),
          tiers: [String.t()],
          patches: [String.t()],
          counted_games: non_neg_integer(),
          min_games: non_neg_integer(),
          sort: sort(),
          only_pool: boolean(),
          rows: [ElixirLolCode.MetaBoard.TierRow.t()],
          low_sample_rows: [ElixirLolCode.MetaBoard.TierRow.t()]
        }
end

defmodule ElixirLolCode.MetaBoard.MatchupRow do
  @moduledoc """
  Ein Lane-Duell aus Sicht des betrachteten Champions gegen `opponent`.

  - `win_rate`, `confidence`: Prozent; `confidence` = Wilson-Untergrenze der eigenen Siege,
    `loss_confidence` = Wilson-Untergrenze der Niederlagen (für „schwere“ Matchups).
  - `*_diff_*`: Ø „Champion minus Gegner“ bei Minute 10/15 (nur Spiele mit Timeline),
    `nil` ohne solche Spiele.
  """
  @enforce_keys [:opponent, :label]
  defstruct [
    :opponent,
    :label,
    games: 0,
    wins: 0,
    losses: 0,
    win_rate: 0.0,
    confidence: 0.0,
    loss_confidence: 0.0,
    gold_diff_10: nil,
    gold_diff_15: nil,
    cs_diff_10: nil,
    cs_diff_15: nil,
    xp_diff_10: nil,
    xp_diff_15: nil,
    low_sample: true
  ]

  @type t :: %__MODULE__{
          opponent: String.t(),
          label: String.t(),
          games: non_neg_integer(),
          wins: non_neg_integer(),
          losses: non_neg_integer(),
          win_rate: float(),
          confidence: float(),
          loss_confidence: float(),
          gold_diff_10: float() | nil,
          gold_diff_15: float() | nil,
          cs_diff_10: float() | nil,
          cs_diff_15: float() | nil,
          xp_diff_10: float() | nil,
          xp_diff_15: float() | nil,
          low_sample: boolean()
        }
end

defmodule ElixirLolCode.MetaBoard.ChampionDetail do
  @moduledoc """
  Meta-Detail eines Champions in einer Rolle.

  - `stats`: Kennzahlen als `TierRow` (`nil`, wenn der Champion in der Rolle keine Spiele hat).
  - `good_matchups` / `bad_matchups`: je bis zu 6 Duelle mit genug Spielen, sortiert nach
    vorsichtiger Sieg- bzw. Niederlagenrate; `matchups`: alle Duelle, häufigste zuerst.
  - `builds`: je `Meta.BuildStat.kind` eine Liste `Insights.Row`s (Schlüssel im Format der
    `BuildsComponents`: Item-Kern als ID-Liste, Item/Keystone als ID, Zauber als ID-Liste,
    Skill-Reihenfolge als `["Q", "E", "W"]`).
  - `static`: statische Daten für die Icons (`%{version, items, runes, spells}`).
  """
  defstruct [
    :champion,
    :label,
    :role,
    :stats,
    static: %{version: nil, items: %{}, runes: %{}, spells: %{}},
    tiers: [],
    patches: [],
    good_matchups: [],
    bad_matchups: [],
    matchups: [],
    builds: %{core: [], first_item: [], keystone: [], spells: [], skill_order: []}
  ]

  @type t :: %__MODULE__{
          champion: String.t(),
          label: String.t(),
          role: String.t(),
          stats: ElixirLolCode.MetaBoard.TierRow.t() | nil,
          static: %{version: String.t() | nil, items: map(), runes: map(), spells: map()},
          tiers: [String.t()],
          patches: [String.t()],
          good_matchups: [ElixirLolCode.MetaBoard.MatchupRow.t()],
          bad_matchups: [ElixirLolCode.MetaBoard.MatchupRow.t()],
          matchups: [ElixirLolCode.MetaBoard.MatchupRow.t()],
          builds: %{atom() => [ElixirLolCode.Insights.Row.t()]}
        }
end
