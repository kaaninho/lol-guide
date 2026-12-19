defmodule ElixirLolCode.PatchDiff.Core do
  @moduledoc """
  Functional Core „Was der Patch für deine Champions geändert hat“: vergleicht die
  Meta-Werte (Silber + Gold, `Meta.Read.Core.tiers/0`) eines Champions in einer Rolle im
  aktuellen Patch mit dem Vorpatch. Eingabe: Patch-Übersicht (`MetaStore.patch_summary/0`)
  und rohe Store-Zeilen der beiden jüngsten Patches. Keine IO.

  ## Signifikanz

  Eine Winrate-Änderung gilt als echt (`significant?/4`), wenn
  1. beide Patches mindestens `min_games/0` Spiele haben (#{30} beim Champion,
     #{20} je Lane-Duell) und
  2. der Abstand größer ist als die kombinierte Unsicherheit beider Winrates:
     `|p₁ − p₂| > 1,96 · √(p₁(1−p₁)/n₁ + p₂(1−p₂)/n₂)` (zweiseitiger Test auf 95 %).

  Darunter heißt es ehrlich „zu wenige Daten“ (`trend: :too_few`) bzw. „im Rauschen“
  (`:steady`). Zur Anzeige liefert jede Seite zusätzlich ihr 95-%-Wilson-Intervall.

  ## Builds und Matchups

  - Build-Arten `:core` (nur vollständige 3-Item-Kerne), `:first_item`, `:keystone`: je
    Patch die häufigste Wahl. „Neu beliebt“ (`changed?`), wenn beide Patches mindestens
    #{20} Spiele dieser Art haben und die Top-Wahl eine andere ist.
  - Matchups: Duelle mit mindestens #{20} Spielen in BEIDEN Patches, sortiert nach dem
    Betrag der Winrate-Änderung; die #{3} stärksten.

  ## Neuer Patch

  Hat der aktuelle Patch weniger als #{300} gezählte Spiele, ist er „neu“ (Hinweis „Neuer
  Patch – noch wenige Daten“). Ein Datum kennt die Patch-Übersicht nicht.
  """

  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, MatchupStat}
  alias ElixirLolCode.Meta.Core, as: MetaCore
  alias ElixirLolCode.Meta.Read.Core, as: ReadCore

  alias ElixirLolCode.PatchDiff.{
    BuildPick,
    BuildShift,
    ChampionDiff,
    MatchupShift,
    Overview,
    Side
  }

  @min_games 30
  @min_matchup_games 20
  @min_build_games 20
  @new_patch_games 300
  @max_matchups 3
  @z 1.96
  @build_kinds [:core, :first_item, :keystone]

  @type summary :: ReadCore.summary()

  @doc "Mindestzahl Spiele je Patch für eine Aussage zur Champion-Winrate."
  @spec min_games() :: pos_integer()
  def min_games, do: @min_games

  @doc "Mindestzahl Spiele je Patch für ein Lane-Duell."
  @spec min_matchup_games() :: pos_integer()
  def min_matchup_games, do: @min_matchup_games

  @doc "Mindestzahl Spiele je Patch und Build-Art für „neu beliebt“."
  @spec min_build_games() :: pos_integer()
  def min_build_games, do: @min_build_games

  @doc "Unter so vielen gezählten Spielen gilt der aktuelle Patch als neu."
  @spec new_patch_games() :: pos_integer()
  def new_patch_games, do: @new_patch_games

  # ---------------------------------------------------------------------------
  # Patches
  # ---------------------------------------------------------------------------

  @doc "`{aktueller, voriger}` Patch (Ligen aus `Meta.Read.Core.tiers/0`); fehlende sind `nil`."
  @spec patches(summary()) :: {String.t() | nil, String.t() | nil}
  def patches(summary) do
    case ReadCore.query_patches(summary) do
      [current, previous] -> {current, previous}
      [current] -> {current, nil}
      [] -> {nil, nil}
    end
  end

  @doc "Gezählte Spiele (Silber + Gold) in `patch`."
  @spec patch_games(summary(), String.t() | nil) :: non_neg_integer()
  def patch_games(_summary, nil), do: 0

  def patch_games(summary, patch) do
    tiers = ReadCore.tiers()

    summary
    |> Enum.filter(&(&1.patch == patch and &1.tier in tiers))
    |> Enum.sum_by(& &1.games)
  end

  @doc "Ist der aktuelle Patch neu (weniger als `new_patch_games/0` gezählte Spiele)?"
  @spec new_patch?(summary()) :: boolean()
  def new_patch?(summary) do
    case patches(summary) do
      {nil, _} -> false
      {current, _} -> patch_games(summary, current) < @new_patch_games
    end
  end

  @doc "Übersicht für die Kachel aus den einzelnen Champion-Vergleichen (`nil` fallen weg)."
  @spec overview(summary(), [ChampionDiff.t() | nil], map()) :: Overview.t()
  def overview(summary, diffs, names \\ %{}) do
    {current, previous} = patches(summary)

    %Overview{
      current_patch: current,
      previous_patch: previous,
      current_games: patch_games(summary, current),
      new_patch?: new_patch?(summary),
      champions: Enum.reject(diffs, &is_nil/1),
      names: names
    }
  end

  # ---------------------------------------------------------------------------
  # Rolle
  # ---------------------------------------------------------------------------

  @doc """
  Rolle für den Vergleich: `role`, falls gesetzt, sonst die Rolle mit den meisten Spielen
  des Champions in `rows` (Champion-Zeilen); `nil` ohne Daten.
  """
  @spec role([ChampionStat.t()], String.t(), String.t() | nil) :: String.t() | nil
  def role(_rows, _champion, role) when is_binary(role) and role != "", do: role

  def role(rows, champion, _role) do
    rows
    |> relevant(champion)
    |> Enum.group_by(& &1.role, & &1.games)
    |> Enum.map(fn {role, games} -> {role, Enum.sum(games)} end)
    |> Enum.filter(fn {_role, games} -> games > 0 end)
    |> Enum.sort_by(fn {role, games} -> {-games, role} end)
    |> case do
      [{role, _} | _] -> role
      [] -> nil
    end
  end

  # ---------------------------------------------------------------------------
  # Champion-Vergleich
  # ---------------------------------------------------------------------------

  @doc """
  Vergleich aktueller Patch vs. Vorpatch für `champion` in `role`. Zeilen: Champion-,
  Matchup- und Build-Zeilen (gegen alle, `opponent: ""`) des Champions; andere Champions,
  Rollen, Ligen und Patches werden ignoriert. `nil`, wenn es in keinem der beiden Patches
  Spiele gibt.
  """
  @spec champion(
          summary(),
          String.t(),
          String.t(),
          [ChampionStat.t()],
          [MatchupStat.t()],
          [BuildStat.t()]
        ) :: ChampionDiff.t() | nil
  def champion(summary, champion, role, champion_rows, matchup_rows, build_rows) do
    {current_patch, previous_patch} = patches(summary)

    rows =
      champion_rows |> relevant(champion) |> Enum.filter(&(&1.role == role))

    current = champion_side(summary, rows, current_patch)
    previous = champion_side(summary, rows, previous_patch)

    if current == nil and previous == nil do
      nil
    else
      %ChampionDiff{
        champion: champion,
        role: role,
        status: status(previous_patch, current, previous),
        current_patch: current_patch,
        previous_patch: previous_patch,
        current: current,
        previous: previous,
        win_rate_delta: delta(current, previous, :win_rate),
        pick_rate_delta: delta(current, previous, :pick_rate),
        kda_delta: delta(current, previous, :kda),
        trend: trend(current, previous, @min_games),
        builds: builds(build_rows, champion, role, current_patch, previous_patch),
        matchups: matchups(matchup_rows, champion, role, current_patch, previous_patch)
      }
    end
  end

  defp status(nil, _current, _previous), do: :only_one_patch
  defp status(_patch, nil, _previous), do: :missing_current
  defp status(_patch, _current, nil), do: :missing_previous
  defp status(_patch, _current, _previous), do: :ok

  defp champion_side(_summary, _rows, nil), do: nil

  defp champion_side(summary, rows, patch) do
    case Enum.filter(rows, &(&1.patch == patch)) do
      [] ->
        nil

      patch_rows ->
        [stat] = patch_rows |> Enum.map(&%{&1 | champion: ""}) |> MetaCore.sum_champion_stats()

        if stat.games == 0 do
          nil
        else
          %{
            side(stat.wins, stat.games)
            | pick_rate: percent(stat.games, patch_games(summary, patch)),
              kda: Float.round((stat.kills + stat.assists) / max(stat.deaths, 1), 2)
          }
        end
    end
  end

  defp side(wins, games) do
    %Side{
      games: games,
      wins: wins,
      win_rate: percent(wins, games),
      interval: wilson(wins, games)
    }
  end

  defp delta(%Side{} = current, %Side{} = previous, :win_rate),
    do: Float.round((current.wins / current.games - previous.wins / previous.games) * 100, 1)

  defp delta(%Side{} = current, %Side{} = previous, field) do
    case {Map.fetch!(current, field), Map.fetch!(previous, field)} do
      {a, b} when is_number(a) and is_number(b) -> Float.round(a - b, 2)
      _ -> nil
    end
  end

  defp delta(_current, _previous, _field), do: nil

  defp trend(%Side{games: n1} = current, %Side{games: n2} = previous, min)
       when n1 >= min and n2 >= min do
    cond do
      not significant?(current.wins, n1, previous.wins, n2) -> :steady
      current.wins / n1 > previous.wins / n2 -> :up
      true -> :down
    end
  end

  defp trend(_current, _previous, _min), do: :too_few

  # ---------------------------------------------------------------------------
  # Statistik
  # ---------------------------------------------------------------------------

  @doc """
  95-%-Wilson-Intervall der Winrate `wins / games` in Prozent (eine Nachkommastelle);
  `nil` ohne Spiele.
  """
  @spec wilson(non_neg_integer(), non_neg_integer()) :: {float(), float()} | nil
  def wilson(_wins, 0), do: nil

  def wilson(wins, games) do
    p = wins / games
    z2 = @z * @z
    denominator = 1 + z2 / games
    center = (p + z2 / (2 * games)) / denominator
    half = @z * :math.sqrt(p * (1 - p) / games + z2 / (4 * games * games)) / denominator

    {Float.round(max(center - half, 0.0) * 100, 1), Float.round(min(center + half, 1.0) * 100, 1)}
  end

  @doc """
  Unterscheiden sich die Winrates `w1/n1` und `w2/n2` mehr als ihre kombinierte
  Unsicherheit (1,96 Standardfehler der Differenz)? Ohne Spiele `false`.
  """
  @spec significant?(non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          boolean()
  def significant?(_w1, n1, _w2, n2) when n1 == 0 or n2 == 0, do: false

  def significant?(w1, n1, w2, n2) do
    p1 = w1 / n1
    p2 = w2 / n2
    se = :math.sqrt(p1 * (1 - p1) / n1 + p2 * (1 - p2) / n2)

    if se == 0.0, do: p1 != p2, else: abs(p1 - p2) > @z * se
  end

  # ---------------------------------------------------------------------------
  # Builds
  # ---------------------------------------------------------------------------

  defp builds(rows, champion, role, current_patch, previous_patch) do
    rows =
      rows
      |> relevant(champion)
      |> Enum.filter(&(&1.role == role and &1.opponent == "" and &1.kind in @build_kinds))
      |> Enum.flat_map(fn row ->
        case ReadCore.parse_key(row.kind, row.key) do
          nil -> []
          key -> [%{row | key: key}]
        end
      end)

    for kind <- @build_kinds do
      kind_rows = Enum.filter(rows, &(&1.kind == kind))
      current = ranked(kind_rows, current_patch)
      previous = ranked(kind_rows, previous_patch)
      top_current = List.first(current)
      top_previous = List.first(previous)

      enough? =
        top_current != nil and top_previous != nil and top_current.total >= @min_build_games and
          top_previous.total >= @min_build_games

      %BuildShift{
        kind: kind,
        current: top_current,
        previous: top_previous,
        previous_now: top_previous && Enum.find(current, &(&1.key == top_previous.key)),
        enough?: enough?,
        changed?: enough? and top_current.key != top_previous.key
      }
    end
  end

  # Alle Wahlen einer Build-Art in `patch`, häufigste zuerst.
  defp ranked(_rows, nil), do: []

  defp ranked(rows, patch) do
    groups =
      rows
      |> Enum.filter(&(&1.patch == patch))
      |> Enum.group_by(& &1.key)
      |> Enum.map(fn {key, group} ->
        {key, Enum.sum_by(group, & &1.games), Enum.sum_by(group, & &1.wins)}
      end)
      |> Enum.filter(fn {_key, games, _wins} -> games > 0 end)

    total = Enum.sum_by(groups, fn {_key, games, _wins} -> games end)

    groups
    |> Enum.map(fn {key, games, wins} ->
      %BuildPick{
        key: key,
        games: games,
        wins: wins,
        win_rate: percent(wins, games),
        share: percent(games, total),
        total: total
      }
    end)
    |> Enum.sort_by(&{-&1.games, -(&1.win_rate || 0.0), inspect(&1.key)})
  end

  # ---------------------------------------------------------------------------
  # Matchups
  # ---------------------------------------------------------------------------

  defp matchups(_rows, _champion, _role, _current, nil), do: []
  defp matchups(_rows, _champion, _role, nil, _previous), do: []

  defp matchups(rows, champion, role, current_patch, previous_patch) do
    rows
    |> relevant(champion)
    |> Enum.filter(&(&1.role == role and is_binary(&1.opponent) and &1.opponent != ""))
    |> Enum.group_by(&String.downcase(&1.opponent))
    |> Enum.flat_map(fn {_key, [first | _] = group} ->
      current = duel_side(group, current_patch)
      previous = duel_side(group, previous_patch)

      if current.games >= @min_matchup_games and previous.games >= @min_matchup_games do
        [
          %MatchupShift{
            opponent: first.opponent,
            current: current,
            previous: previous,
            delta: delta(current, previous, :win_rate),
            significant?: significant?(current.wins, current.games, previous.wins, previous.games)
          }
        ]
      else
        []
      end
    end)
    |> Enum.sort_by(&{-abs(&1.delta), &1.opponent})
    |> Enum.take(@max_matchups)
  end

  defp duel_side(rows, patch) do
    rows = Enum.filter(rows, &(&1.patch == patch))
    side(Enum.sum_by(rows, & &1.wins), Enum.sum_by(rows, & &1.games))
  end

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  # Zeilen dieses Champions (ohne Groß-/Kleinschreibung) in den gezählten Ligen.
  defp relevant(rows, champion) do
    tiers = ReadCore.tiers()
    key = String.downcase(champion)

    Enum.filter(rows, fn row ->
      row.tier in tiers and is_binary(row.champion) and String.downcase(row.champion) == key
    end)
  end

  defp percent(_part, 0), do: nil
  defp percent(part, total), do: Float.round(part / total * 100, 1)
end
