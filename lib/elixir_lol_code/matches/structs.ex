defmodule ElixirLolCode.Matches.PlayerGame do
  @moduledoc """
  Ein Match aus Sicht EINES Teilnehmers (pro Match werden alle 10 gespeichert).
  Das ist die zentrale Eingabe für die Insights-Analysen.

  Timeline-Felder (`*_at_10`, `*_at_15`, `deaths_before_15`) sind `nil`, wenn keine
  Timeline vorliegt oder kein Lane-Gegner ermittelt werden konnte. Diffs sind immer
  "ich minus Lane-Gegner". Raten (`damage_share`, `kill_participation`) liegen in 0.0..1.0.
  """
  @enforce_keys [:match_id, :puuid]
  defstruct [
    :match_id,
    :puuid,
    :game_name,
    :tag_line,
    :platform,
    :queue_id,
    :patch,
    :started_at,
    :ended_at,
    :duration_seconds,
    :team_id,
    :team_position,
    :champion_name,
    :win,
    :kills,
    :deaths,
    :assists,
    :cs,
    :gold,
    :champion_damage,
    :damage_share,
    :kill_participation,
    :vision_score,
    :opponent_puuid,
    :opponent_champion_name,
    :gold_diff_at_10,
    :gold_diff_at_15,
    :cs_diff_at_10,
    :cs_diff_at_15,
    :xp_diff_at_10,
    :xp_diff_at_15,
    :deaths_before_15,
    remake: false,
    first_blood: false,
    dragon_takedowns: 0,
    baron_takedowns: 0,
    herald_takedowns: 0,
    turret_takedowns: 0,
    allies: [],
    enemies: []
  ]

  @typedoc "Mitspieler/Gegner (ohne den Spieler selbst bei allies)."
  @type teammate :: %{
          puuid: String.t(),
          game_name: String.t() | nil,
          champion_name: String.t(),
          team_position: String.t()
        }

  @type t :: %__MODULE__{
          match_id: String.t(),
          puuid: String.t(),
          game_name: String.t() | nil,
          tag_line: String.t() | nil,
          platform: String.t() | nil,
          queue_id: integer() | nil,
          patch: String.t() | nil,
          started_at: DateTime.t() | nil,
          ended_at: DateTime.t() | nil,
          duration_seconds: non_neg_integer(),
          team_id: integer() | nil,
          team_position: String.t(),
          champion_name: String.t(),
          win: boolean(),
          kills: non_neg_integer(),
          deaths: non_neg_integer(),
          assists: non_neg_integer(),
          cs: non_neg_integer(),
          gold: non_neg_integer(),
          champion_damage: non_neg_integer(),
          damage_share: float() | nil,
          kill_participation: float() | nil,
          vision_score: non_neg_integer(),
          opponent_puuid: String.t() | nil,
          opponent_champion_name: String.t() | nil,
          gold_diff_at_10: integer() | nil,
          gold_diff_at_15: integer() | nil,
          cs_diff_at_10: integer() | nil,
          cs_diff_at_15: integer() | nil,
          xp_diff_at_10: integer() | nil,
          xp_diff_at_15: integer() | nil,
          deaths_before_15: non_neg_integer() | nil,
          remake: boolean(),
          first_blood: boolean(),
          dragon_takedowns: non_neg_integer(),
          baron_takedowns: non_neg_integer(),
          herald_takedowns: non_neg_integer(),
          turret_takedowns: non_neg_integer(),
          allies: [teammate()],
          enemies: [teammate()]
        }
end

defmodule ElixirLolCode.Matches.TrackedPlayer do
  @moduledoc """
  Ein Spieler, dessen Historie gespeichert wird. Jeder gesuchte Spieler wird getrackt.
  `auto_sync` = periodischer Hintergrund-Sync an/aus (manueller Sync geht immer).
  """
  @enforce_keys [:puuid, :platform]
  defstruct [
    :puuid,
    :game_name,
    :tag_line,
    :platform,
    :last_synced_at,
    auto_sync: false,
    backfill_target: 1000,
    backfilled_count: 0,
    backfill_done: false
  ]

  @type t :: %__MODULE__{
          puuid: String.t(),
          game_name: String.t() | nil,
          tag_line: String.t() | nil,
          platform: String.t(),
          last_synced_at: DateTime.t() | nil,
          auto_sync: boolean(),
          backfill_target: pos_integer(),
          backfilled_count: non_neg_integer(),
          backfill_done: boolean()
        }
end
