defmodule ElixirLolCode.Matchups.Opponent do
  @moduledoc """
  Ein auswählbarer Gegner-Champion für die Matchup-Karte im Live-Spiel.
  `likely?` markiert den per Heuristik bestimmten Lane-Gegner (`LiveGame.Core.lane_opponent/3`).
  """
  @enforce_keys [:champion_id]
  defstruct [:champion_id, :champion_name, likely?: false]

  @type t :: %__MODULE__{
          champion_id: String.t(),
          champion_name: String.t() | nil,
          likely?: boolean()
        }
end

defmodule ElixirLolCode.Matchups.Card do
  @moduledoc """
  „Dein Matchup“: eigene Historie mit `champion` gegen den Lane-Gegner `opponent`
  (Data-Dragon-IDs, `*_label` = Anzeigenamen).

  Bilanzen (`LiveGame.Record`, ohne Remakes):
    * `record` – genau dieses Matchup (eigener Champion vs. Gegner-Champion)
    * `champion_record` – eigener Champion gegen alle Gegner
    * `opponent_record` – gegen den Gegner-Champion mit beliebigem eigenen Champion

  `sample`: `:none` (Matchup nie gespielt), `:small` (unter `min_games` Spielen) oder `:solid`.

  `scope` sagt, worauf sich `lane`, `deaths`, `build` und `tips` beziehen: `:matchup`,
  `:champion` (Fallback, wenn das Matchup nie gespielt wurde) oder `:none` (keine Daten).
  `scope_games` = Spiele dieser Basis.

    * `lane`: Ø Diffs (du minus Lane-Gegner) `%{gold: %{at_10, at_15}, cs: …, xp: …}` plus
      `games` = Spiele mit Timeline-Diffs; Werte `nil` ohne Daten.
    * `deaths`: `avg_before_15` (Ø Tode vor 15:00 aus den gespeicherten Spielen),
      `top_minutes` (häufigste Todesminuten `%{minute: 0..14, deaths}`, max. 3, nach Minute),
      `gank_share` (Prozent, `nil` ohne Tode), `deaths_total` und `lane_games`
      (Spiele mit Lane-Details).
    * `build`: je bis zu 2 `Insights.Row`s für `keystones`, `summoner_spells`, `first_items`
      und `item_cores` (aus `Builds.Core.analysis/3`), `games` = Spiele mit Build.
    * `tips`: bis zu 3 `%{kind, text}` aus `LaneDetails.Core.analyze/2`.

  `meta`: Meta-Werte des Duells (Silber/Gold) und mit den eigenen gemischte Werte, siehe
  `Matchups.Core.put_meta/2`; `nil` ohne Meta-Daten.
  """
  @enforce_keys [:champion, :opponent]
  defstruct [
    :champion,
    :opponent,
    :champion_label,
    :opponent_label,
    record: %ElixirLolCode.LiveGame.Record{},
    champion_record: %ElixirLolCode.LiveGame.Record{},
    opponent_record: %ElixirLolCode.LiveGame.Record{},
    sample: :none,
    min_games: 5,
    scope: :none,
    scope_games: 0,
    lane: %{
      gold: %{at_10: nil, at_15: nil},
      cs: %{at_10: nil, at_15: nil},
      xp: %{at_10: nil, at_15: nil},
      games: 0
    },
    deaths: %{
      avg_before_15: nil,
      top_minutes: [],
      gank_share: nil,
      deaths_total: 0,
      lane_games: 0
    },
    build: %{keystones: [], summoner_spells: [], first_items: [], item_cores: [], games: 0},
    tips: [],
    meta: nil
  ]

  @type win_record :: ElixirLolCode.LiveGame.Record.t()
  @type rows :: [ElixirLolCode.Insights.Row.t()]
  @type at :: %{at_10: float() | nil, at_15: float() | nil}

  @type t :: %__MODULE__{
          champion: String.t(),
          opponent: String.t(),
          champion_label: String.t() | nil,
          opponent_label: String.t() | nil,
          record: win_record(),
          champion_record: win_record(),
          opponent_record: win_record(),
          sample: :none | :small | :solid,
          min_games: pos_integer(),
          scope: :matchup | :champion | :none,
          scope_games: non_neg_integer(),
          lane: %{gold: at(), cs: at(), xp: at(), games: non_neg_integer()},
          deaths: %{
            avg_before_15: float() | nil,
            top_minutes: [%{minute: 0..14, deaths: pos_integer()}],
            gank_share: float() | nil,
            deaths_total: non_neg_integer(),
            lane_games: non_neg_integer()
          },
          build: %{
            keystones: rows(),
            summoner_spells: rows(),
            first_items: rows(),
            item_cores: rows(),
            games: non_neg_integer()
          },
          tips: [%{kind: atom(), text: String.t()}],
          meta: map() | nil
        }
end
