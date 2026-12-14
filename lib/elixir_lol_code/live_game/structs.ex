defmodule ElixirLolCode.LiveGame.Spell do
  @moduledoc "Beschwörerzauber eines Teilnehmers (`image` = Data-Dragon-Bildname, sonst `nil`)."
  @enforce_keys [:id]
  defstruct [:id, :name, :image]

  @type t :: %__MODULE__{id: integer(), name: String.t(), image: String.t() | nil}
end

defmodule ElixirLolCode.LiveGame.Mastery do
  @moduledoc "Ein Champion aus den Top-Masteries eines Spielers."
  @enforce_keys [:champion_key]
  defstruct [:champion_key, :champion_id, :champion_name, level: 0, points: 0]

  @type t :: %__MODULE__{
          champion_key: integer(),
          champion_id: String.t() | nil,
          champion_name: String.t(),
          level: non_neg_integer(),
          points: non_neg_integer()
        }
end

defmodule ElixirLolCode.LiveGame.Participant do
  @moduledoc """
  Ein Teilnehmer des laufenden Spiels.

  `champion_id` ist die Data-Dragon-ID ("MonkeyKing") oder `nil`, wenn der numerische
  `champion_key` unbekannt ist. `rank_status`/`mastery_status`: `:ok` (geladen),
  `:error` (Abfrage fehlgeschlagen) oder `:skipped` (z. B. Bot ohne PUUID).
  `solo_rank` ist `nil`, wenn der Spieler in Solo/Duo ungerankt ist.
  """
  @enforce_keys [:team_id]
  defstruct [
    :puuid,
    :team_id,
    :game_name,
    :tag_line,
    :champion_key,
    :champion_id,
    :champion_name,
    :solo_rank,
    me?: false,
    bot?: false,
    smite?: false,
    spells: [],
    rank_status: :skipped,
    masteries: [],
    mastery_status: :skipped
  ]

  @type status :: :ok | :error | :skipped

  @type t :: %__MODULE__{
          puuid: String.t() | nil,
          team_id: integer(),
          game_name: String.t() | nil,
          tag_line: String.t() | nil,
          champion_key: integer() | nil,
          champion_id: String.t() | nil,
          champion_name: String.t(),
          solo_rank: ElixirLolCode.Profiles.RankedEntry.t() | nil,
          me?: boolean(),
          bot?: boolean(),
          smite?: boolean(),
          spells: [ElixirLolCode.LiveGame.Spell.t()],
          rank_status: status(),
          masteries: [ElixirLolCode.LiveGame.Mastery.t()],
          mastery_status: status()
        }
end

defmodule ElixirLolCode.LiveGame.Team do
  @moduledoc "Ein Team (100 = blau, 200 = rot). `mine?` = Team des gesuchten Spielers."
  @enforce_keys [:team_id]
  defstruct [:team_id, :side, mine?: false, participants: []]

  @type t :: %__MODULE__{
          team_id: integer(),
          side: :blue | :red | :other,
          mine?: boolean(),
          participants: [ElixirLolCode.LiveGame.Participant.t()]
        }
end

defmodule ElixirLolCode.LiveGame.Record do
  @moduledoc """
  Eigene Bilanz aus gespeicherten Solo/Duo-Spielen (ohne Remakes).
  `avg_gold_diff_at_15` = Ø Gold-Diff @15 (du minus Lane-Gegner) über die
  `gold_diff_games` Spiele mit Timeline, sonst `nil`.
  """
  defstruct games: 0,
            wins: 0,
            losses: 0,
            win_rate: 0.0,
            avg_gold_diff_at_15: nil,
            gold_diff_games: 0

  @type t :: %__MODULE__{
          games: non_neg_integer(),
          wins: non_neg_integer(),
          losses: non_neg_integer(),
          win_rate: float(),
          avg_gold_diff_at_15: integer() | nil,
          gold_diff_games: non_neg_integer()
        }
end

defmodule ElixirLolCode.LiveGame.EnemyMatchup do
  @moduledoc """
  Eigene Bilanz gegen einen Gegner-Champion als Lane-Gegner: insgesamt (`vs_champion`)
  und mit dem aktuell gespielten eigenen Champion (`with_my_champion`).
  `likely_lane_opponent?` markiert den per Heuristik vermuteten Lane-Gegner
  (siehe `ElixirLolCode.LiveGame.Core.lane_opponent/3`).
  """
  @enforce_keys [:enemy]
  defstruct [
    :enemy,
    vs_champion: %ElixirLolCode.LiveGame.Record{},
    with_my_champion: %ElixirLolCode.LiveGame.Record{},
    likely_lane_opponent?: false
  ]

  @type t :: %__MODULE__{
          enemy: ElixirLolCode.LiveGame.Participant.t(),
          vs_champion: ElixirLolCode.LiveGame.Record.t(),
          with_my_champion: ElixirLolCode.LiveGame.Record.t(),
          likely_lane_opponent?: boolean()
        }
end

defmodule ElixirLolCode.LiveGame.Game do
  @moduledoc """
  View-Model eines laufenden Spiels aus Sicht des gesuchten Spielers.

  `teams`: eigenes Team zuerst. `enemy_matchups`: je Gegner die eigene Bilanz
  (leer, wenn der Spieler nicht unter den Teilnehmern ist).
  `lane_heuristic`: wie der Lane-Gegner bestimmt wurde (`:smite`, `:history`) oder `nil`.
  """
  @enforce_keys [:game_id]
  defstruct [
    :game_id,
    :queue_id,
    :queue_name,
    :game_mode,
    :platform,
    :started_at,
    :duration_seconds,
    :me,
    :lane_heuristic,
    teams: [],
    enemy_matchups: []
  ]

  @type t :: %__MODULE__{
          game_id: integer(),
          queue_id: integer() | nil,
          queue_name: String.t(),
          game_mode: String.t() | nil,
          platform: String.t() | nil,
          started_at: DateTime.t() | nil,
          duration_seconds: non_neg_integer(),
          me: ElixirLolCode.LiveGame.Participant.t() | nil,
          lane_heuristic: :smite | :history | nil,
          teams: [ElixirLolCode.LiveGame.Team.t()],
          enemy_matchups: [ElixirLolCode.LiveGame.EnemyMatchup.t()]
        }
end
