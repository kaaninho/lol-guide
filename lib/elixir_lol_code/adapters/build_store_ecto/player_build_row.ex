defmodule ElixirLolCode.Adapters.BuildStoreEcto.PlayerBuildRow do
  @moduledoc false
  # Adapter-Detail: eine Zeile pro abgeleitetem Build (Match + Spieler).
  use Ecto.Schema

  @timestamps_opts [type: :utc_datetime_usec]

  @fields [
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
    :items,
    :item_purchases,
    :summoner_spells,
    :skill_order
  ]

  schema "player_builds" do
    field :match_id, :string
    field :puuid, :string
    field :champion_name, :string
    field :opponent_champion_name, :string
    field :team_position, :string
    field :win, :boolean
    field :patch, :string
    field :ended_at, :utc_datetime_usec
    field :keystone, :integer
    field :primary_style, :integer
    field :secondary_style, :integer
    field :items, {:array, :integer}, default: []
    field :item_purchases, {:array, :integer}, default: []
    field :summoner_spells, {:array, :integer}, default: []
    field :skill_order, {:array, :string}, default: []

    timestamps()
  end

  @doc false
  def fields, do: @fields
end
