defmodule ElixirLolCode.MetaBoard do
  @moduledoc """
  Imperative Shell der Meta-Ansicht (`/meta`): liest die aggregierten Meta-Daten über
  `Ports.MetaStore`, Anzeigenamen (`Champions`), statische Daten (`StaticData`) und den
  eigenen Champion-Pool (`Ports.MatchStore`) und übergibt alles an `MetaBoard.Core`.

  Eigener Pool: getrackte Spieler mit Auto-Sync (sonst der getrackte Spieler mit den
  meisten gespeicherten Spielen), deren letzte 300 Solo/Duo-Spiele.
  """

  alias ElixirLolCode.{Champions, StaticData}
  alias ElixirLolCode.MetaBoard.{ChampionDetail, Core, TierList}
  alias ElixirLolCode.Ports.{MatchStore, MetaStore}

  @queue_id 420
  @pool_games_per_player 300
  @fallback_version "16.24.1"

  @doc """
  Tierliste einer Rolle. Optionen: `role` (Standard `"MIDDLE"`), `tiers` (Standard
  Silber + Gold), `sort`, `pool` (Champion-IDs, siehe `pool/0`), `only_pool`.
  """
  @spec tier_list(keyword()) :: TierList.t()
  def tier_list(opts \\ []) do
    store = MetaStore.impl()
    role = Keyword.get(opts, :role, "MIDDLE")
    tiers = Keyword.get(opts, :tiers, Core.parse_tiers(nil))
    summary = store.patch_summary()
    patches = Core.overview_patches(summary, tiers)

    rows =
      if patches == [],
        do: [],
        else: store.champion_stats(patches: patches, tiers: tiers, role: role)

    Core.tier_list(rows,
      role: role,
      tiers: tiers,
      patches: patches,
      counted_games: Core.counted_games(summary, patches, tiers),
      names: Champions.names(),
      pool: Keyword.get(opts, :pool, []),
      only_pool: Keyword.get(opts, :only_pool, false),
      sort: Keyword.get(opts, :sort, :confidence)
    )
  end

  @doc "Champion-Detail (Kennzahlen, Matchups, Builds) in einer Rolle. Optionen wie `tier_list/1`."
  @spec champion(String.t(), keyword()) :: ChampionDetail.t()
  def champion(champion, opts \\ []) do
    store = MetaStore.impl()
    role = Keyword.get(opts, :role, "MIDDLE")
    tiers = Keyword.get(opts, :tiers, Core.parse_tiers(nil))
    summary = store.patch_summary()
    filter = [champion: champion, role: role, tiers: tiers]

    patches =
      case Core.current_patch(summary, tiers) do
        nil ->
          []

        current ->
          current_rows = store.champion_stats([{:patches, [current]} | filter])
          Core.detail_patches(summary, tiers, current_rows)
      end

    {champion_rows, matchup_rows, build_rows} =
      if patches == [] do
        {[], [], []}
      else
        filter = [{:patches, patches} | filter]

        {store.champion_stats(filter), store.matchup_stats(filter),
         store.build_stats([{:opponent, ""} | filter])}
      end

    version = Core.ddragon_version(patches, default_version())

    Core.champion_detail(champion_rows, matchup_rows, build_rows,
      champion: champion,
      role: role,
      tiers: tiers,
      patches: patches,
      counted_games: Core.counted_games(summary, patches, tiers),
      names: Champions.names(),
      pool: Keyword.get(opts, :pool, []),
      static: %{
        version: version,
        items: StaticData.items(version),
        runes: StaticData.runes(version),
        spells: StaticData.summoner_spells(version)
      }
    )
  end

  @doc "Gezählte Spiele insgesamt (alle Patches und Ligen)."
  @spec total_games() :: non_neg_integer()
  def total_games do
    MetaStore.impl().patch_summary() |> Enum.map(& &1.games) |> Enum.sum()
  end

  @doc """
  Eigener Champion-Pool (Mid/Top) als `%{champion => spiele}`. Ohne getrackte Spieler leer.
  """
  @spec pool() :: %{String.t() => pos_integer()}
  def pool do
    store = MatchStore.impl()

    store
    |> pool_players()
    |> Enum.flat_map(
      &store.player_games(&1.puuid, queue_id: @queue_id, limit: @pool_games_per_player)
    )
    |> Core.pool()
  end

  defp pool_players(store) do
    case store.list_tracked_players(auto_sync: true) do
      [] ->
        store.list_tracked_players([])
        |> Enum.max_by(&store.count_player_games(&1.puuid, queue_id: @queue_id), fn -> nil end)
        |> List.wrap()

      players ->
        players
    end
  end

  defp default_version,
    do: Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)
end
