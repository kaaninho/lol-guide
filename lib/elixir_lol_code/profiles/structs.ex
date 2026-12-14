defmodule ElixirLolCode.Profiles.RankedEntry do
  @moduledoc "Ein Ranglisten-Eintrag (Solo/Duo oder Flex)."
  @enforce_keys [:queue]
  defstruct [:queue, :tier, :rank, :league_points, :wins, :losses, :win_rate, hot_streak: false]

  @type queue :: :solo_duo | :flex | {:other, String.t()}
  @type t :: %__MODULE__{
          queue: queue(),
          tier: String.t() | nil,
          rank: String.t() | nil,
          league_points: non_neg_integer() | nil,
          wins: non_neg_integer(),
          losses: non_neg_integer(),
          win_rate: float(),
          hot_streak: boolean()
        }
end

defmodule ElixirLolCode.Profiles.MatchSummary do
  @moduledoc "Zusammenfassung eines Matches aus Sicht eines Spielers."
  @enforce_keys [:match_id]
  defstruct [
    :match_id,
    :queue_id,
    :queue_name,
    :champion_name,
    :champion_level,
    :team_position,
    :win,
    :kills,
    :deaths,
    :assists,
    :kda,
    :cs,
    :cs_per_minute,
    :gold,
    :vision_score,
    :duration_seconds,
    :ended_at,
    :remake,
    :game_version,
    items: [],
    summoner_spells: []
  ]

  @type t :: %__MODULE__{
          match_id: String.t(),
          queue_id: integer(),
          queue_name: String.t(),
          champion_name: String.t(),
          champion_level: integer(),
          team_position: String.t(),
          win: boolean(),
          kills: non_neg_integer(),
          deaths: non_neg_integer(),
          assists: non_neg_integer(),
          kda: float(),
          cs: non_neg_integer(),
          cs_per_minute: float(),
          gold: non_neg_integer(),
          vision_score: non_neg_integer(),
          duration_seconds: non_neg_integer(),
          ended_at: DateTime.t() | nil,
          remake: boolean(),
          game_version: String.t() | nil,
          items: [non_neg_integer()],
          summoner_spells: [non_neg_integer()]
        }
end

defmodule ElixirLolCode.Profiles.Stats do
  @moduledoc "Aggregierte Werte über eine Liste von Matches (Remakes zählen nicht)."
  defstruct games: 0,
            wins: 0,
            losses: 0,
            win_rate: 0.0,
            avg_kills: 0.0,
            avg_deaths: 0.0,
            avg_assists: 0.0,
            kda: 0.0,
            top_champions: []

  @type t :: %__MODULE__{
          games: non_neg_integer(),
          wins: non_neg_integer(),
          losses: non_neg_integer(),
          win_rate: float(),
          avg_kills: float(),
          avg_deaths: float(),
          avg_assists: float(),
          kda: float(),
          top_champions: [
            %{champion_name: String.t(), games: pos_integer(), wins: non_neg_integer()}
          ]
        }
end

defmodule ElixirLolCode.Profiles.Profile do
  @moduledoc "Komplettes Beschwörer-Profil."
  @enforce_keys [:puuid, :game_name, :tag_line, :platform]
  defstruct [
    :puuid,
    :game_name,
    :tag_line,
    :platform,
    :summoner_level,
    :profile_icon_id,
    :game_version,
    ranked: [],
    matches: [],
    stats: %ElixirLolCode.Profiles.Stats{}
  ]

  @type t :: %__MODULE__{
          puuid: String.t(),
          game_name: String.t(),
          tag_line: String.t(),
          platform: String.t(),
          summoner_level: integer() | nil,
          profile_icon_id: integer() | nil,
          game_version: String.t() | nil,
          ranked: [ElixirLolCode.Profiles.RankedEntry.t()],
          matches: [ElixirLolCode.Profiles.MatchSummary.t()],
          stats: ElixirLolCode.Profiles.Stats.t()
        }
end
