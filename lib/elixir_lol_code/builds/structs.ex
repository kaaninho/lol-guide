defmodule ElixirLolCode.Builds.PlayerBuild do
  @moduledoc """
  Der Build EINES Spielers in EINEM Solo/Duo-Match (abgeleitet aus Roh-Match und
  Roh-Timeline, siehe `Builds.Core.derive/3`). Remakes werden nicht abgeleitet.

  - `items`: finale Items (`item0`..`item5`, ohne leere Slots und ohne Trinket)
  - `item_purchases`: alle Käufe laut Timeline (`ITEM_PURCHASED`) in Reihenfolge,
    rückgängig gemachte Käufe (`ITEM_UNDO`) entfernt. Welche davon „fertige“ Items sind,
    entscheidet erst die Auswertung mit Data-Dragon-Daten (`StaticData.Core`) – so kann sich
    die Definition ändern, ohne neu abzuleiten. Leer ohne Timeline.
  - `keystone`, `primary_style`, `secondary_style`: Rune-IDs aus `perks`
  - `summoner_spells`: `[summoner1Id, summoner2Id]`
  - `skill_order`: Skillpunkte in Reihenfolge (`SKILL_LEVEL_UP`, nur `NORMAL`) als
    "Q"/"W"/"E"/"R". Leer ohne Timeline.
  """
  @enforce_keys [:match_id, :puuid]
  defstruct [
    :match_id,
    :puuid,
    :champion_name,
    :opponent_champion_name,
    :team_position,
    :win,
    :patch,
    :ended_at,
    :keystone,
    :primary_style,
    :secondary_style,
    items: [],
    item_purchases: [],
    summoner_spells: [],
    skill_order: []
  ]

  @type skill :: String.t()
  @type t :: %__MODULE__{
          match_id: String.t(),
          puuid: String.t(),
          champion_name: String.t() | nil,
          opponent_champion_name: String.t() | nil,
          team_position: String.t() | nil,
          win: boolean() | nil,
          patch: String.t() | nil,
          ended_at: DateTime.t() | nil,
          keystone: non_neg_integer() | nil,
          primary_style: non_neg_integer() | nil,
          secondary_style: non_neg_integer() | nil,
          items: [non_neg_integer()],
          item_purchases: [non_neg_integer()],
          summoner_spells: [non_neg_integer()],
          skill_order: [skill()]
        }
end

defmodule ElixirLolCode.Builds.Analysis do
  @moduledoc """
  Build-Auswertung für einen eigenen Champion (optional nur gegen einen Gegner-Champion).
  Jede Liste besteht aus `Insights.Row`s (gleiche Konventionen: Winrate und vorsichtige
  Winrate in Prozent, `low_sample` unter `min_games` Spielen).

  - `item_cores`: key = die ersten 3 fertigen Items in Kaufreihenfolge (`[id, id, id]`)
  - `first_items`: key = erstes fertiges Item (`id`)
  - `keystones`: key = Keystone-ID
  - `rune_trees`: key = `{primary_style, secondary_style}`
  - `summoner_spells`: key = sortiertes Paar `[id, id]` (D/F-Belegung egal)
  - `skill_orders`: key = Max-Reihenfolge, z. B. `["Q", "E", "W"]`
  - `timeline_games`: Spiele mit Timeline-Daten (Basis für Items und Skills)
  """
  defstruct champion: nil,
            opponent: nil,
            games: 0,
            wins: 0,
            losses: 0,
            win_rate: 0.0,
            timeline_games: 0,
            item_cores: [],
            first_items: [],
            keystones: [],
            rune_trees: [],
            summoner_spells: [],
            skill_orders: []

  @type rows :: [ElixirLolCode.Insights.Row.t()]
  @type t :: %__MODULE__{
          champion: String.t() | nil,
          opponent: String.t() | nil,
          games: non_neg_integer(),
          wins: non_neg_integer(),
          losses: non_neg_integer(),
          win_rate: float(),
          timeline_games: non_neg_integer(),
          item_cores: rows(),
          first_items: rows(),
          keystones: rows(),
          rune_trees: rows(),
          summoner_spells: rows(),
          skill_orders: rows()
        }
end
