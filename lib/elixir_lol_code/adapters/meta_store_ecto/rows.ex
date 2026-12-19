defmodule ElixirLolCode.Adapters.MetaStoreEcto.SeenMatchRow do
  @moduledoc false
  use Ecto.Schema

  @primary_key false
  schema "meta_seen_matches" do
    field :match_id, :string, primary_key: true
    field :patch, :string
    field :tier, :string
    field :inserted_at, :utc_datetime_usec
  end
end

defmodule ElixirLolCode.Adapters.MetaStoreEcto.ChampionStatRow do
  @moduledoc false
  use Ecto.Schema

  @keys [:patch, :tier, :champion, :role]
  @counters [
    :games,
    :wins,
    :kills,
    :deaths,
    :assists,
    :physical_share,
    :magic_share,
    :true_share
  ]

  @primary_key false
  schema "meta_champion_stats" do
    field :patch, :string, primary_key: true
    field :tier, :string, primary_key: true
    field :champion, :string, primary_key: true
    field :role, :string, primary_key: true
    field :games, :integer
    field :wins, :integer
    field :kills, :integer
    field :deaths, :integer
    field :assists, :integer
    field :physical_share, :float
    field :magic_share, :float
    field :true_share, :float
  end

  def keys, do: @keys
  def counters, do: @counters
end

defmodule ElixirLolCode.Adapters.MetaStoreEcto.MatchupStatRow do
  @moduledoc false
  use Ecto.Schema

  @keys [:patch, :tier, :champion, :role, :opponent]
  @counters [
    :games,
    :wins,
    :timeline_games_10,
    :timeline_games_15,
    :gold_diff_10,
    :gold_diff_15,
    :cs_diff_10,
    :cs_diff_15,
    :xp_diff_10,
    :xp_diff_15
  ]

  @primary_key false
  schema "meta_matchup_stats" do
    field :patch, :string, primary_key: true
    field :tier, :string, primary_key: true
    field :champion, :string, primary_key: true
    field :role, :string, primary_key: true
    field :opponent, :string, primary_key: true
    field :games, :integer
    field :wins, :integer
    field :timeline_games_10, :integer
    field :timeline_games_15, :integer
    field :gold_diff_10, :integer
    field :gold_diff_15, :integer
    field :cs_diff_10, :integer
    field :cs_diff_15, :integer
    field :xp_diff_10, :integer
    field :xp_diff_15, :integer
  end

  def keys, do: @keys
  def counters, do: @counters
end

defmodule ElixirLolCode.Adapters.MetaStoreEcto.BuildStatRow do
  @moduledoc false
  use Ecto.Schema

  @keys [:patch, :tier, :champion, :role, :kind, :opponent, :key]
  @counters [:games, :wins]

  @primary_key false
  schema "meta_build_stats" do
    field :patch, :string, primary_key: true
    field :tier, :string, primary_key: true
    field :champion, :string, primary_key: true
    field :role, :string, primary_key: true
    # Atom im Struct, String in der DB
    field :kind, :string, primary_key: true
    field :opponent, :string, primary_key: true
    field :key, :string, primary_key: true
    field :games, :integer
    field :wins, :integer
  end

  def keys, do: @keys
  def counters, do: @counters
end
