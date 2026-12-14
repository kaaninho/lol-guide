defmodule ElixirLolCode.Adapters.MatchStoreEcto.PlayerGameRow do
  @moduledoc false
  # Adapter-Detail: eine Zeile pro Teilnehmer und Match. allies/enemies werden beim
  # Lesen aus den anderen Zeilen desselben Matches rekonstruiert.
  use Ecto.Schema

  @timestamps_opts [type: :utc_datetime_usec]

  @scalar_fields [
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
    :remake,
    :first_blood,
    :dragon_takedowns,
    :baron_takedowns,
    :herald_takedowns,
    :turret_takedowns
  ]

  @doc "Alle PlayerGame-Felder, die 1:1 als Spalte gespeichert werden."
  def scalar_fields, do: @scalar_fields

  schema "player_games" do
    field :match_id, :string
    field :puuid, :string
    field :slot, :integer, default: 0
    field :game_name, :string
    field :tag_line, :string
    field :platform, :string
    field :queue_id, :integer
    field :patch, :string
    field :started_at, :utc_datetime_usec
    field :ended_at, :utc_datetime_usec
    field :duration_seconds, :integer
    field :team_id, :integer
    field :team_position, :string
    field :champion_name, :string
    field :win, :boolean
    field :kills, :integer
    field :deaths, :integer
    field :assists, :integer
    field :cs, :integer
    field :gold, :integer
    field :champion_damage, :integer
    field :damage_share, :float
    field :kill_participation, :float
    field :vision_score, :integer
    field :opponent_puuid, :string
    field :opponent_champion_name, :string
    field :gold_diff_at_10, :integer
    field :gold_diff_at_15, :integer
    field :cs_diff_at_10, :integer
    field :cs_diff_at_15, :integer
    field :xp_diff_at_10, :integer
    field :xp_diff_at_15, :integer
    field :deaths_before_15, :integer
    field :remake, :boolean, default: false
    field :first_blood, :boolean, default: false
    field :dragon_takedowns, :integer, default: 0
    field :baron_takedowns, :integer, default: 0
    field :herald_takedowns, :integer, default: 0
    field :turret_takedowns, :integer, default: 0

    timestamps()
  end
end
