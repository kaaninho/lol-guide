defmodule ElixirLolCode.Meta.Core do
  @moduledoc """
  Functional Core der Meta-Daten: Patch-Logik und Summieren roher Store-Zeilen.

  Geteilt von Crawler (Patch aus `gameVersion`), Auswertung und Anzeige. Keine IO.

  Patch-Regel der Anzeige (`patches_for/3`): Standard ist nur der aktuelle Patch
  (höchster mit Daten). Hat das betrachtete Objekt dort weniger als `min_games` Spiele,
  kommt der vorige Patch dazu.
  """

  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, MatchupStat}

  @doc """
  Patch-Schlüssel `"Major.Minor"` aus einer `gameVersion` wie `"16.24.512.1234"`.
  `nil` bei unbrauchbarer Eingabe.
  """
  @spec patch_key(term()) :: String.t() | nil
  def patch_key(version) when is_binary(version) do
    case String.split(version, ".") do
      [major, minor | _] ->
        with {ma, ""} <- Integer.parse(major), {mi, ""} <- Integer.parse(minor) do
          "#{ma}.#{mi}"
        else
          _ -> nil
        end

      _ ->
        nil
    end
  end

  def patch_key(_), do: nil

  @doc "Patches numerisch absteigend sortiert, ohne Duplikate (`\"16.10\"` > `\"16.9\"`)."
  @spec sort_patches([String.t()]) :: [String.t()]
  def sort_patches(patches) do
    patches
    |> Enum.uniq()
    |> Enum.sort_by(&patch_tuple/1, :desc)
  end

  @doc "Aktueller Patch = höchster Patch in der Übersicht (`MetaStore.patch_summary/0`), sonst `nil`."
  @spec current_patch([%{patch: String.t()}]) :: String.t() | nil
  def current_patch(summary) do
    summary |> Enum.map(& &1.patch) |> sort_patches() |> List.first()
  end

  @doc """
  Welche Patches für ein Objekt gezählt werden: `[aktueller]`, oder `[aktueller, voriger]`,
  wenn `games_in_current` (Spiele des Objekts im aktuellen Patch) unter `min_games` liegt
  und es einen vorigen Patch gibt. `[]` ohne Daten.
  """
  @spec patches_for([String.t()], non_neg_integer(), non_neg_integer()) :: [String.t()]
  def patches_for(patches, games_in_current, min_games) do
    case sort_patches(patches) do
      [] -> []
      [current] -> [current]
      [current, _ | _] when games_in_current >= min_games -> [current]
      [current, previous | _] -> [current, previous]
    end
  end

  @doc "Summiert Champion-Zeilen je `{champion, role}`; `patch`/`tier` werden `nil`."
  @spec sum_champion_stats([ChampionStat.t()]) :: [ChampionStat.t()]
  def sum_champion_stats(rows) do
    sum_by(rows, &{&1.champion, &1.role}, fn {champion, role} ->
      %ChampionStat{patch: nil, tier: nil, champion: champion, role: role}
    end)
  end

  @doc "Summiert Matchup-Zeilen je `{champion, role, opponent}`; `patch`/`tier` werden `nil`."
  @spec sum_matchup_stats([MatchupStat.t()]) :: [MatchupStat.t()]
  def sum_matchup_stats(rows) do
    sum_by(rows, &{&1.champion, &1.role, &1.opponent}, fn {champion, role, opponent} ->
      %MatchupStat{patch: nil, tier: nil, champion: champion, role: role, opponent: opponent}
    end)
  end

  @doc "Summiert Build-Zeilen je `{champion, role, kind, opponent, key}`; `patch`/`tier` werden `nil`."
  @spec sum_build_stats([BuildStat.t()]) :: [BuildStat.t()]
  def sum_build_stats(rows) do
    sum_by(rows, &{&1.champion, &1.role, &1.kind, &1.opponent, &1.key}, fn
      {champion, role, kind, opponent, key} ->
        %BuildStat{
          patch: nil,
          tier: nil,
          champion: champion,
          role: role,
          kind: kind,
          opponent: opponent,
          key: key
        }
    end)
  end

  @doc "Winrate 0.0..1.0 aus `wins`/`games`, `nil` ohne Spiele."
  @spec win_rate(%{games: non_neg_integer(), wins: non_neg_integer()}) :: float() | nil
  def win_rate(%{games: 0}), do: nil
  def win_rate(%{games: games, wins: wins}), do: wins / games

  # -- intern ---------------------------------------------------------------

  @dimension_keys [:__struct__, :patch, :tier, :champion, :role, :opponent, :kind, :key]

  defp sum_by(rows, key_fun, empty_fun) do
    rows
    |> Enum.group_by(key_fun)
    |> Enum.map(fn {key, group} -> Enum.reduce(group, empty_fun.(key), &add_counters/2) end)
  end

  defp add_counters(row, acc) do
    row
    |> Map.from_struct()
    |> Map.drop(@dimension_keys)
    |> Enum.reduce(acc, fn {field, value}, acc -> Map.update!(acc, field, &(&1 + value)) end)
  end

  defp patch_tuple(patch) do
    patch
    |> String.split(".")
    |> Enum.map(fn part ->
      case Integer.parse(part) do
        {n, _} -> n
        :error -> 0
      end
    end)
    |> List.to_tuple()
  end
end
