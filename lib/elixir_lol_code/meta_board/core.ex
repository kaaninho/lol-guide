defmodule ElixirLolCode.MetaBoard.Core do
  @moduledoc """
  Functional Core der Meta-Ansicht (`/meta`): Filter, Patch-Wahl, Tierliste,
  Champion-Detail (Matchups, Builds) und der eigene Champion-Pool. Nur reine Funktionen;
  Eingaben sind rohe `Ports.MetaStore`-Zeilen bzw. `PlayerGame`s.

  Schwellen:
  - Tierliste: ab 20 Spielen in der Rolle (`tier_min_games/0`), darunter „wenige Daten“.
  - Patch-Regel (`Meta.Core.patches_for/3`): Übersicht nimmt den vorigen Patch dazu, wenn
    im aktuellen Patch weniger als 300 Spiele gezählt sind; das Champion-Detail, wenn
    der Champion dort weniger als 50 Spiele in der Rolle hat.
  - Matchups: ab 10 Spielen „belastbar“; Builds: ab 10 Spielen.
  - Pool: Champions mit mindestens 3 eigenen Spielen auf Mid/Top.
  - Standardsortierung: vorsichtige Winrate (Wilson-Untergrenze), dann Spiele.
  """

  alias ElixirLolCode.Champions.Core, as: ChampionsCore
  alias ElixirLolCode.Insights.Core, as: InsightsCore
  alias ElixirLolCode.Insights.Row
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, MatchupStat}
  alias ElixirLolCode.Meta.Core, as: MetaCore
  alias ElixirLolCode.MetaBoard.{ChampionDetail, MatchupRow, TierList, TierRow}

  @roles ~w(TOP JUNGLE MIDDLE BOTTOM UTILITY)
  @default_role "MIDDLE"
  @tiers ~w(SILVER GOLD)
  @sorts [:confidence, :win_rate, :games, :pick_rate]
  @pool_roles ~w(MIDDLE TOP)

  @tier_min_games 20
  @overview_min_patch_games 300
  @detail_min_patch_games 50
  @matchup_min_games 10
  @build_min_games 10
  @matchup_list_size 6
  @build_list_size 8
  @pool_min_games 3
  @first_values_games 200

  # -- Konstanten / Filter -------------------------------------------------------

  @doc "Rollen (`teamPosition`) in Anzeigereihenfolge."
  @spec roles() :: [String.t()]
  def roles, do: @roles

  @doc "Mindestzahl Spiele für die Tierliste."
  @spec tier_min_games() :: pos_integer()
  def tier_min_games, do: @tier_min_games

  @doc "Ab etwa so vielen gezählten Spielen zeigt die Tierliste erste Werte (Leerzustand)."
  @spec first_values_games() :: pos_integer()
  def first_values_games, do: @first_values_games

  @doc "Rolle aus einem URL-Parameter; Unbekanntes → `\"MIDDLE\"`."
  @spec parse_role(term()) :: String.t()
  def parse_role(role) when role in @roles, do: role
  def parse_role(_), do: @default_role

  @doc ~S|Ligen-Filter aus einem URL-Parameter: `"SILVER"`/`"GOLD"` → nur diese, sonst beide.|
  @spec parse_tiers(term()) :: [String.t()]
  def parse_tiers(tier) when tier in @tiers, do: [tier]
  def parse_tiers(_), do: @tiers

  @doc "Sortierung aus einem URL-Parameter; Standard `:confidence`."
  @spec parse_sort(term()) :: TierList.sort()
  def parse_sort(sort) when is_binary(sort) do
    Enum.find(@sorts, :confidence, &(Atom.to_string(&1) == sort))
  end

  def parse_sort(_), do: :confidence

  # -- Patches -------------------------------------------------------------------

  @doc "Gezählte Spiele in `patches` × `tiers` laut `MetaStore.patch_summary/0`."
  @spec counted_games([map()], [String.t()], [String.t()]) :: non_neg_integer()
  def counted_games(summary, patches, tiers) do
    summary
    |> Enum.filter(&(&1.patch in patches and &1.tier in tiers))
    |> Enum.map(& &1.games)
    |> Enum.sum()
  end

  @doc """
  Patches der Übersicht für die gewählten Ligen: aktueller Patch (höchster mit Daten in
  diesen Ligen), bei weniger als #{@overview_min_patch_games} gezählten Spielen dort plus
  der vorige.
  """
  @spec overview_patches([map()], [String.t()]) :: [String.t()]
  def overview_patches(summary, tiers) do
    relevant = Enum.filter(summary, &(&1.tier in tiers and &1.games > 0))

    case MetaCore.current_patch(relevant) do
      nil ->
        []

      current ->
        relevant
        |> Enum.map(& &1.patch)
        |> MetaCore.patches_for(
          counted_games(relevant, [current], tiers),
          @overview_min_patch_games
        )
    end
  end

  @doc """
  Patches des Champion-Details: aktueller Patch der Ligen; hat der Champion dort (Rolle,
  `current_rows` = seine Zeilen im aktuellen Patch) weniger als #{@detail_min_patch_games}
  Spiele, kommt der vorige dazu.
  """
  @spec detail_patches([map()], [String.t()], [ChampionStat.t()]) :: [String.t()]
  def detail_patches(summary, tiers, current_rows) do
    relevant = Enum.filter(summary, &(&1.tier in tiers and &1.games > 0))
    games = current_rows |> Enum.map(& &1.games) |> Enum.sum()

    relevant
    |> Enum.map(& &1.patch)
    |> MetaCore.patches_for(games, @detail_min_patch_games)
  end

  @doc "Aktueller Patch (höchster mit Daten) für die gewählten Ligen, `nil` ohne Daten."
  @spec current_patch([map()], [String.t()]) :: String.t() | nil
  def current_patch(summary, tiers) do
    summary |> Enum.filter(&(&1.tier in tiers and &1.games > 0)) |> MetaCore.current_patch()
  end

  @doc ~S|Data-Dragon-Version zum neuesten Patch (`"16.24"` → `"16.24.1"`), sonst `fallback`.|
  @spec ddragon_version([String.t()], String.t()) :: String.t()
  def ddragon_version(patches, fallback) do
    case MetaCore.sort_patches(patches) do
      [latest | _] -> latest <> ".1"
      [] -> fallback
    end
  end

  # -- Tierliste -------------------------------------------------------------------

  @doc """
  Tierliste aus rohen Champion-Zeilen (beliebig viele Patches/Ligen; gezählt wird nur
  `role`). Optionen: `role`, `tiers`, `patches`, `counted_games` (Nenner der Pick-Rate),
  `names` (Anzeigenamen), `pool` (Champion-IDs), `only_pool`, `sort`, `min_games`.
  """
  @spec tier_list([ChampionStat.t()], keyword()) :: TierList.t()
  def tier_list(rows, opts \\ []) do
    role = Keyword.get(opts, :role, @default_role)
    counted = Keyword.get(opts, :counted_games, 0)
    min_games = Keyword.get(opts, :min_games, @tier_min_games)
    pool = pool_set(Keyword.get(opts, :pool, []))
    only_pool = Keyword.get(opts, :only_pool, false)
    sort = Keyword.get(opts, :sort, :confidence)

    all =
      rows
      |> Enum.filter(&(&1.role == role))
      |> MetaCore.sum_champion_stats()
      |> Enum.filter(&(&1.games > 0))
      |> Enum.map(&tier_row(&1, counted, min_games, pool, opts))
      |> Enum.filter(&(not only_pool or &1.in_pool))
      |> sort_rows(sort)

    %TierList{
      role: role,
      tiers: Keyword.get(opts, :tiers, @tiers),
      patches: Keyword.get(opts, :patches, []),
      counted_games: counted,
      min_games: min_games,
      sort: sort,
      only_pool: only_pool,
      rows: Enum.reject(all, & &1.low_sample),
      low_sample_rows: Enum.filter(all, & &1.low_sample)
    }
  end

  defp tier_row(%ChampionStat{} = stat, counted, min_games, pool, opts) do
    games = stat.games

    %TierRow{
      champion: stat.champion,
      label: label(stat.champion, opts),
      role: stat.role,
      games: games,
      wins: stat.wins,
      losses: games - stat.wins,
      win_rate: percent(stat.wins, games),
      confidence: confidence(stat.wins, games),
      pick_rate: if(counted > 0, do: percent(games, counted)),
      kills: avg(stat.kills, games),
      deaths: avg(stat.deaths, games),
      assists: avg(stat.assists, games),
      kda: Float.round((stat.kills + stat.assists) / max(stat.deaths, 1), 2),
      damage: %{
        physical: avg_percent(stat.physical_share, games),
        magic: avg_percent(stat.magic_share, games),
        true: avg_percent(stat.true_share, games)
      },
      low_sample: games < min_games,
      in_pool: MapSet.member?(pool, stat.champion)
    }
  end

  defp sort_rows(rows, :win_rate), do: Enum.sort_by(rows, &{-&1.win_rate, -&1.games, &1.label})
  defp sort_rows(rows, :games), do: Enum.sort_by(rows, &{-&1.games, -&1.confidence, &1.label})

  defp sort_rows(rows, :pick_rate),
    do: Enum.sort_by(rows, &{-(&1.pick_rate || 0.0), -&1.confidence, &1.label})

  defp sort_rows(rows, _confidence),
    do: Enum.sort_by(rows, &{-&1.confidence, -&1.games, &1.label})

  # -- Champion-Detail -------------------------------------------------------------

  @doc """
  Champion-Detail aus rohen Zeilen (schon auf Champion/Rolle/Patches/Ligen gefiltert,
  `builds` nur mit `opponent: ""`). Optionen: `champion`, `role`, `tiers`, `patches`,
  `counted_games`, `names`, `pool`, `static` (`%{version, items, runes, spells}`).
  """
  @spec champion_detail([ChampionStat.t()], [MatchupStat.t()], [BuildStat.t()], keyword()) ::
          ChampionDetail.t()
  def champion_detail(champion_rows, matchup_rows, build_rows, opts) do
    champion = Keyword.fetch!(opts, :champion)
    role = Keyword.get(opts, :role, @default_role)
    static = Keyword.get(opts, :static, %{})

    stats =
      champion_rows
      |> Enum.filter(&(&1.champion == champion and &1.role == role))
      |> MetaCore.sum_champion_stats()
      |> Enum.map(
        &tier_row(
          &1,
          Keyword.get(opts, :counted_games, 0),
          @tier_min_games,
          pool_set(Keyword.get(opts, :pool, [])),
          opts
        )
      )
      |> List.first()

    matchups =
      matchup_rows
      |> Enum.filter(&(&1.champion == champion and &1.role == role))
      |> MetaCore.sum_matchup_stats()
      |> Enum.filter(&(&1.games > 0))
      |> Enum.map(&matchup_row(&1, opts))

    solid = Enum.reject(matchups, & &1.low_sample)

    %ChampionDetail{
      champion: champion,
      label: label(champion, opts),
      role: role,
      stats: stats,
      static: Map.merge(%ChampionDetail{}.static, static),
      tiers: Keyword.get(opts, :tiers, @tiers),
      patches: Keyword.get(opts, :patches, []),
      good_matchups:
        solid
        |> Enum.filter(&(&1.win_rate >= 50))
        |> Enum.sort_by(&{-&1.confidence, -&1.games, &1.label})
        |> Enum.take(@matchup_list_size),
      bad_matchups:
        solid
        |> Enum.filter(&(&1.win_rate < 50))
        |> Enum.sort_by(&{-&1.loss_confidence, -&1.games, &1.label})
        |> Enum.take(@matchup_list_size),
      matchups: Enum.sort_by(matchups, &{-&1.games, &1.label}),
      builds: builds(build_rows, champion, role, static)
    }
  end

  defp matchup_row(%MatchupStat{} = stat, opts) do
    games = stat.games
    losses = games - stat.wins

    %MatchupRow{
      opponent: stat.opponent,
      label: label(stat.opponent, opts),
      games: games,
      wins: stat.wins,
      losses: losses,
      win_rate: percent(stat.wins, games),
      confidence: confidence(stat.wins, games),
      loss_confidence: confidence(losses, games),
      gold_diff_10: avg(stat.gold_diff_10, stat.timeline_games_10),
      gold_diff_15: avg(stat.gold_diff_15, stat.timeline_games_15),
      cs_diff_10: avg(stat.cs_diff_10, stat.timeline_games_10),
      cs_diff_15: avg(stat.cs_diff_15, stat.timeline_games_15),
      xp_diff_10: avg(stat.xp_diff_10, stat.timeline_games_10),
      xp_diff_15: avg(stat.xp_diff_15, stat.timeline_games_15),
      low_sample: games < @matchup_min_games
    }
  end

  defp builds(build_rows, champion, role, static) do
    summed =
      build_rows
      |> Enum.filter(&(&1.champion == champion and &1.role == role and &1.opponent == ""))
      |> MetaCore.sum_build_stats()
      |> Enum.group_by(& &1.kind)

    Map.new(BuildStat.kinds(), fn kind ->
      rows =
        summed
        |> Map.get(kind, [])
        |> Enum.flat_map(&build_row(&1, static))
        |> Enum.sort_by(&{-&1.confidence, -&1.games, &1.label})
        |> Enum.take(@build_list_size)

      {kind, rows}
    end)
  end

  defp build_row(%BuildStat{games: games} = stat, static) when games > 0 do
    case parse_build_key(stat.kind, stat.key) do
      nil ->
        []

      key ->
        [
          %Row{
            key: key,
            label: build_label(stat.kind, key, static),
            games: games,
            wins: stat.wins,
            losses: games - stat.wins,
            win_rate: percent(stat.wins, games),
            confidence: confidence(stat.wins, games),
            low_sample: games < @build_min_games,
            metrics: %{}
          }
        ]
    end
  end

  defp build_row(_stat, _static), do: []

  @doc """
  Übersetzt einen Build-Schlüssel des `MetaStore` in das Format der Build-Anzeige:
  `:core` `"3153-6673-3031"` → `[3153, 6673, 3031]` (nur vollständige Kerne mit 3 Items;
  kürzere stammen aus früh beendeten Spielen → `nil`), `:first_item`/`:keystone` → Integer,
  `:spells` `"4-14"` → `[4, 14]`, `:skill_order` `"Q>E>W"` → `["Q", "E", "W"]`.
  Unbrauchbare Schlüssel → `nil`.
  """
  @spec parse_build_key(BuildStat.kind(), String.t()) :: term() | nil
  def parse_build_key(:core, key) when is_binary(key) do
    case key |> String.split("-", trim: true) |> Enum.map(&parse_int/1) do
      [a, b, c] = ids when is_integer(a) and is_integer(b) and is_integer(c) -> ids
      _ -> nil
    end
  end

  def parse_build_key(:spells, key) when is_binary(key) do
    ids = key |> String.split("-", trim: true) |> Enum.map(&parse_int/1)
    if ids != [] and Enum.all?(ids, &is_integer/1), do: ids
  end

  def parse_build_key(kind, key) when kind in [:first_item, :keystone] and is_binary(key),
    do: parse_int(key)

  def parse_build_key(:skill_order, key) when is_binary(key) do
    case String.split(key, ">", trim: true) do
      [] -> nil
      skills -> if Enum.all?(skills, &(&1 in ~w(Q W E R))), do: skills
    end
  end

  def parse_build_key(_kind, _key), do: nil

  defp build_label(:core, ids, static), do: Enum.map_join(ids, " → ", &item_name(static, &1))
  defp build_label(:first_item, id, static), do: item_name(static, id)
  defp build_label(:keystone, id, static), do: lookup(Map.get(static, :runes, %{}), id, "Rune")

  defp build_label(:spells, ids, static),
    do: Enum.map_join(ids, " + ", &lookup(Map.get(static, :spells, %{}), &1, "Zauber"))

  defp build_label(:skill_order, skills, _static), do: Enum.join(skills, " > ")

  defp item_name(static, id), do: lookup(Map.get(static, :items, %{}), id, "Item")

  defp lookup(catalog, id, kind) do
    case Map.get(catalog, id) do
      %{name: name} when is_binary(name) -> name
      _ -> "#{kind} #{id}"
    end
  end

  defp parse_int(string) do
    case Integer.parse(string) do
      {n, ""} -> n
      _ -> nil
    end
  end

  # -- Eigener Pool ----------------------------------------------------------------

  @doc """
  Eigener Champion-Pool aus `PlayerGame`s: Champions mit mindestens `min_games`
  (Standard #{@pool_min_games}) Spielen auf Mid/Top, ohne Remakes, als
  `%{champion => spiele}`.
  """
  @spec pool([PlayerGame.t()], keyword()) :: %{String.t() => pos_integer()}
  def pool(games, opts \\ []) do
    min_games = Keyword.get(opts, :min_games, @pool_min_games)

    games
    |> Enum.filter(
      &(&1.remake != true and &1.team_position in @pool_roles and is_binary(&1.champion_name))
    )
    |> Enum.frequencies_by(& &1.champion_name)
    |> Map.filter(fn {_champion, n} -> n >= min_games end)
  end

  # -- intern ------------------------------------------------------------------------

  defp pool_set(%MapSet{} = set), do: set
  defp pool_set(%{} = map), do: map |> Map.keys() |> MapSet.new()
  defp pool_set(list) when is_list(list), do: MapSet.new(list)

  defp label(id, opts) do
    ChampionsCore.display_name(Keyword.get(opts, :names, %{}), id) || "Unbekannt"
  end

  defp confidence(wins, games),
    do: Float.round(InsightsCore.wilson_lower_bound(wins, games) * 100, 1)

  defp percent(_part, 0), do: 0.0
  defp percent(part, total), do: Float.round(part / total * 100, 1)

  defp avg(_sum, 0), do: nil
  defp avg(sum, count), do: Float.round(sum / count, 1)

  defp avg_percent(_sum, 0), do: nil
  defp avg_percent(sum, count), do: Float.round(sum / count * 100, 1)
end
