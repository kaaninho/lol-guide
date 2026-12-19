defmodule ElixirLolCode.LiveGame.OpponentLabel do
  @moduledoc """
  Regelbasiertes Label im Gegner-Steckbrief (`ElixirLolCode.LiveGame.Opponent.Core`).

  `tone` aus deiner Sicht: `:danger` (Vorsicht), `:warning` (aufpassen),
  `:chance` (Schwäche, die du nutzen kannst), `:info` (neutral).
  """
  @enforce_keys [:key, :text, :tone]
  defstruct [:key, :text, :tone]

  @type key ::
          :one_trick | :first_time | :win_streak | :loss_streak | :autofill | :many_games_today
  @type tone :: :danger | :warning | :chance | :info

  @type t :: %__MODULE__{key: key(), text: String.t(), tone: tone()}
end

defmodule ElixirLolCode.LiveGame.OpponentProfile do
  @moduledoc """
  Steckbrief eines Gegners im Live-Spiel.

  * Rang aus dem bereits geladenen `Participant` (`rank_status`, `solo_rank`).
  * Mastery auf GENAU dem aktuellen Champion: `mastery_status` `:ok` (geladen, auch
    „nie gespielt“ = 0 Punkte) oder `:error`.
  * Verlauf aus den letzten Solo/Duo-Spielen (`games` = ausgewertete Spiele ohne Remakes,
    `missing_games` = Matches, die nicht geladen werden konnten). `champion_*` nur Spiele
    auf dem aktuellen Champion; `kda` = (K + A) / max(T, 1) über diese Spiele, sonst `nil`.
  * `streak`: `{:win | :loss, n}` über alle Champions (neuestes Spiel zuerst), sonst `nil`.
  * `main_role` (`teamPosition`, z. B. "MIDDLE") mit `main_role_games`; `expected_role`:
    vermutete Rolle in diesem Spiel (Zerschmettern → "JUNGLE", sonst häufigste Rolle auf
    dem Champion) oder `nil`.
  * `meta`: Stärke des Champions im aktuellen Patch (`Meta.ChampionView`, Silber/Gold, in
    `expected_role`, sonst seiner meistgespielten Rolle) oder `nil` ohne Meta-Daten.
  """
  @enforce_keys [:puuid]
  defstruct [
    :puuid,
    :game_name,
    :tag_line,
    :champion_key,
    :champion_id,
    :champion_name,
    :solo_rank,
    :kda,
    :avg_kills,
    :avg_deaths,
    :avg_assists,
    :streak,
    :main_role,
    :expected_role,
    :summary,
    :meta,
    rank_status: :skipped,
    mastery_status: :ok,
    mastery_level: 0,
    mastery_points: 0,
    games: 0,
    missing_games: 0,
    games_last_24h: 0,
    champion_games: 0,
    champion_wins: 0,
    champion_win_rate: 0.0,
    main_role_games: 0,
    labels: []
  ]

  @type t :: %__MODULE__{
          puuid: String.t(),
          game_name: String.t() | nil,
          tag_line: String.t() | nil,
          champion_key: integer() | nil,
          champion_id: String.t() | nil,
          champion_name: String.t() | nil,
          solo_rank: ElixirLolCode.Profiles.RankedEntry.t() | nil,
          rank_status: :ok | :error | :skipped,
          mastery_status: :ok | :error,
          mastery_level: non_neg_integer(),
          mastery_points: non_neg_integer(),
          games: non_neg_integer(),
          missing_games: non_neg_integer(),
          games_last_24h: non_neg_integer(),
          champion_games: non_neg_integer(),
          champion_wins: non_neg_integer(),
          champion_win_rate: float(),
          kda: float() | nil,
          avg_kills: float() | nil,
          avg_deaths: float() | nil,
          avg_assists: float() | nil,
          streak: {:win | :loss, pos_integer()} | nil,
          main_role: String.t() | nil,
          main_role_games: non_neg_integer(),
          expected_role: String.t() | nil,
          labels: [ElixirLolCode.LiveGame.OpponentLabel.t()],
          summary: String.t(),
          meta: ElixirLolCode.Meta.ChampionView.t() | nil
        }
end
