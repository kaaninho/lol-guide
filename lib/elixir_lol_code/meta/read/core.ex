defmodule ElixirLolCode.Meta.Read.Core do
  @moduledoc """
  Functional Core der Meta-Lese-API (`ElixirLolCode.Meta`): macht aus rohen
  `MetaStore`-Zeilen und der Patch-Übersicht (`MetaStore.patch_summary/0`) fertige
  Anzeige-Werte (`Meta.ChampionView`, `Meta.MatchupView`, `Meta.BuildsView`,
  `Meta.DamageShare`). Keine IO.

  ## Patch- und Liga-Auswahl

  Gezählt werden immer beide Ligen (`tiers/0`: Silber und Gold) zusammen. Je Objekt gilt die
  Fundament-Regel (`Meta.Core.patches_for/3`): nur der aktuelle Patch; hat das Objekt dort
  weniger Spiele als seine Mindestzahl, kommt der vorige Patch dazu. Mindestzahlen:

  | Objekt | Mindestzahl | Spiele des Objekts = |
  |---|---|---|
  | Champion in Rolle, Schadensprofil | #{50} | Spiele des Champions (in der Rolle) |
  | Matchup | #{30} | Spiele des Duells |
  | Builds | #{30} | größte Spielsumme über die Build-Arten |

  Liegt das Objekt danach weiter unter der Mindestzahl, wird es trotzdem geliefert, aber
  `source.low_sample?` ist gesetzt (Anzeige „wenige Daten“).

  ## Rolle

  Ohne Rolle (`nil`/`""`) wird die Rolle genommen, in der das Objekt in den beiden
  jüngsten Patches die meisten Spiele hat.

  ## Champion-IDs

  Verglichen wird ohne Groß-/Kleinschreibung (Riot schreibt „FiddleSticks“, Data Dragon
  „Fiddlesticks“). `store_ids/1` liefert die Schreibweisen, unter denen der Store abgefragt
  werden muss.
  """

  alias ElixirLolCode.Meta.{
    BuildRow,
    BuildStat,
    BuildsView,
    ChampionStat,
    ChampionView,
    DamageShare,
    MatchupStat,
    MatchupView,
    Source
  }

  alias ElixirLolCode.Meta.Core, as: MetaCore

  @tiers ~w(SILVER GOLD)
  @min_champion_games 50
  @min_matchup_games 30
  @min_build_games 30
  @min_row_games 10
  @max_build_rows 10
  @strong_win_rate 52.0
  @weak_win_rate 48.0

  # Data-Dragon-ID (klein) → abweichende Schreibweisen in match-v5 (`championName`).
  @aliases %{"fiddlesticks" => ["FiddleSticks"]}

  @type summary :: [%{patch: String.t(), tier: String.t(), games: non_neg_integer()}]

  @doc "Gezählte Ligen."
  @spec tiers() :: [String.t()]
  def tiers, do: @tiers

  @doc "Mindestzahl Spiele für Champion/Rolle und Schadensprofile."
  @spec min_champion_games() :: pos_integer()
  def min_champion_games, do: @min_champion_games

  @doc "Mindestzahl Spiele für ein Matchup."
  @spec min_matchup_games() :: pos_integer()
  def min_matchup_games, do: @min_matchup_games

  @doc "Mindestzahl Spiele für Builds."
  @spec min_build_games() :: pos_integer()
  def min_build_games, do: @min_build_games

  @doc "Ab so vielen Spielen gilt eine einzelne Meta-Build-Zeile nicht mehr als „wenige Spiele“."
  @spec min_row_games() :: pos_integer()
  def min_row_games, do: @min_row_games

  @doc """
  Patches, die für eine Abfrage überhaupt in Frage kommen: der aktuelle und der vorige
  (nur Ligen aus `tiers/0`). `[]` ohne Daten.
  """
  @spec query_patches(summary()) :: [String.t()]
  def query_patches(summary), do: summary |> patches() |> Enum.take(2)

  @doc "Schreibweisen einer Champion-ID, unter denen der Store abgefragt wird (die ID zuerst)."
  @spec store_ids(String.t()) :: [String.t()]
  def store_ids(champion) when is_binary(champion),
    do: Enum.uniq([champion | Map.get(@aliases, String.downcase(champion), [])])

  # ---------------------------------------------------------------------------
  # Champion
  # ---------------------------------------------------------------------------

  @doc """
  Meta-Werte eines Champions in `role` (`nil` = meistgespielte Rolle). `rows` = Champion-Zeilen
  dieses Champions (alle Rollen, Patches aus `query_patches/1`). `nil` ohne Daten.
  """
  @spec champion(summary(), [ChampionStat.t()], String.t(), String.t() | nil) ::
          ChampionView.t() | nil
  def champion(summary, rows, champion, role) do
    rows = rows |> tier_rows() |> Enum.filter(&same?(&1.champion, champion))

    with role when is_binary(role) <- pick_role(rows, role),
         role_rows = Enum.filter(rows, &(&1.role == role)),
         {patches, [_ | _] = selected} <-
           select(summary, role_rows, @min_champion_games),
         [stat] <- MetaCore.sum_champion_stats(normalize(selected, champion)) do
      all_roles = rows |> Enum.filter(&(&1.patch in patches)) |> Enum.sum_by(& &1.games)
      total = total_games(summary, patches)
      shares = damage(stat.physical_share, stat.magic_share, stat.true_share)
      win_rate = percent(stat.wins, stat.games)
      source = source(patches, stat.games, @min_champion_games)

      %ChampionView{
        champion: champion,
        role: role,
        source: source,
        games: stat.games,
        wins: stat.wins,
        win_rate: win_rate,
        pick_rate: percent(stat.games, total),
        role_share: percent(stat.games, all_roles),
        kda: round1((stat.kills + stat.assists) / max(stat.deaths, 1)),
        avg_kills: round1(stat.kills / stat.games),
        avg_deaths: round1(stat.deaths / stat.games),
        avg_assists: round1(stat.assists / stat.games),
        physical: shares.physical,
        magic: shares.magic,
        true_damage: shares.true_damage,
        strength: strength(win_rate, source)
      }
    else
      _ -> nil
    end
  end

  # ---------------------------------------------------------------------------
  # Matchup
  # ---------------------------------------------------------------------------

  @doc """
  Meta-Werte des Lane-Duells `champion` gegen `opponent` in `role` (`nil` = Rolle mit den
  meisten Duellen). `rows` = Matchup-Zeilen des Champions (beliebige Gegner/Rollen).
  `nil` ohne Daten.
  """
  @spec matchup(summary(), [MatchupStat.t()], String.t(), String.t() | nil, String.t()) ::
          MatchupView.t() | nil
  def matchup(summary, rows, champion, role, opponent) do
    rows =
      rows
      |> tier_rows()
      |> Enum.filter(&(same?(&1.champion, champion) and same?(&1.opponent, opponent)))

    with role when is_binary(role) <- pick_role(rows, role),
         {patches, [_ | _] = selected} <-
           select(summary, Enum.filter(rows, &(&1.role == role)), @min_matchup_games),
         [stat] <-
           selected
           |> normalize(champion)
           |> Enum.map(&%{&1 | opponent: opponent})
           |> MetaCore.sum_matchup_stats() do
      %MatchupView{
        champion: champion,
        role: role,
        opponent: opponent,
        source: source(patches, stat.games, @min_matchup_games),
        games: stat.games,
        wins: stat.wins,
        win_rate: percent(stat.wins, stat.games),
        gold: diffs(stat.gold_diff_10, stat.gold_diff_15, stat),
        cs: diffs(stat.cs_diff_10, stat.cs_diff_15, stat),
        xp: diffs(stat.xp_diff_10, stat.xp_diff_15, stat),
        timeline_games: %{at_10: stat.timeline_games_10, at_15: stat.timeline_games_15}
      }
    else
      _ -> nil
    end
  end

  @doc """
  Alle Lane-Duelle GEGEN `opponent` in `role` (für Konter-Listen): je Champion, der in den
  `rows` gegen `opponent` gespielt hat, ein `matchup/5`-Ergebnis (Patch-Regel je Duell).
  `rows` = Matchup-Zeilen mit diesem Gegner (beliebige Champions). Ohne Rolle `[]`.
  Reihenfolge: meiste Spiele zuerst, dann Champion.
  """
  @spec matchups_against(summary(), [MatchupStat.t()], String.t(), String.t() | nil) ::
          [MatchupView.t()]
  def matchups_against(summary, rows, opponent, role)
      when is_binary(role) and role != "" and is_binary(opponent) do
    rows
    |> tier_rows()
    |> Enum.filter(&(&1.role == role and same?(&1.opponent, opponent)))
    |> Enum.group_by(&String.downcase(&1.champion))
    |> Enum.flat_map(fn {_key, [first | _] = champion_rows} ->
      List.wrap(matchup(summary, champion_rows, first.champion, role, opponent))
    end)
    |> Enum.sort_by(&{-&1.games, &1.champion})
  end

  def matchups_against(_summary, _rows, _opponent, _role), do: []

  defp diffs(sum_10, sum_15, stat) do
    %{
      at_10: avg(sum_10, stat.timeline_games_10),
      at_15: avg(sum_15, stat.timeline_games_15)
    }
  end

  # ---------------------------------------------------------------------------
  # Builds
  # ---------------------------------------------------------------------------

  @doc """
  Meta-Builds eines Champions in `role` (`nil` = meistgespielte Rolle). `rows` = Build-Zeilen
  des Champions gegen alle (`opponent: ""`) und – falls `opponent` gesetzt – gegen diesen
  Gegner. Ungültige Keys werden verworfen. `nil` ohne Daten gegen alle.
  """
  @spec builds(summary(), [BuildStat.t()], String.t(), String.t() | nil, String.t() | nil) ::
          BuildsView.t() | nil
  def builds(summary, rows, champion, role, opponent) do
    opponent = if opponent in [nil, ""], do: nil, else: opponent

    rows =
      rows
      |> tier_rows()
      |> Enum.filter(&(same?(&1.champion, champion) and parse_key(&1.kind, &1.key) != nil))

    {general, specific} = Enum.split_with(rows, &(&1.opponent == ""))

    with role when is_binary(role) <- pick_role(general, role),
         {patches, [_ | _] = selected} <-
           select(
             summary,
             Enum.filter(general, &(&1.role == role)),
             @min_build_games,
             &kind_games/1
           ) do
      view = %BuildsView{
        champion: champion,
        role: role,
        source: source(patches, kind_games(selected), @min_build_games),
        rows: build_rows(selected, champion)
      }

      with_opponent(view, summary, specific, opponent)
    else
      _ -> nil
    end
  end

  defp with_opponent(view, _summary, _rows, nil), do: view

  defp with_opponent(view, summary, rows, opponent) do
    rows = Enum.filter(rows, &(&1.role == view.role and same?(&1.opponent, opponent)))

    case select(summary, rows, @min_build_games, &kind_games/1) do
      {patches, [_ | _] = selected} ->
        selected = Enum.map(selected, &%{&1 | opponent: opponent})

        %{
          view
          | opponent: opponent,
            opponent_source: source(patches, kind_games(selected), @min_build_games),
            vs_opponent: build_rows(selected, view.champion)
        }

      _ ->
        %{view | opponent: opponent}
    end
  end

  defp build_rows(rows, champion) do
    rows
    |> normalize(champion)
    |> MetaCore.sum_build_stats()
    |> Enum.group_by(& &1.kind)
    |> Map.new(fn {kind, stats} ->
      total = Enum.sum_by(stats, & &1.games)

      rows =
        for %BuildStat{games: games} = stat <- stats, games > 0 do
          %BuildRow{
            kind: kind,
            key: parse_key(kind, stat.key),
            games: games,
            wins: stat.wins,
            win_rate: percent(stat.wins, games),
            share: percent(games, total),
            low_sample: games < @min_row_games
          }
        end
        |> Enum.sort_by(&{-&1.games, -(&1.win_rate || 0.0), inspect(&1.key)})
        |> Enum.take(@max_build_rows)

      {kind, rows}
    end)
  end

  # Größte Spielsumme über die Build-Arten (jede Art zählt jedes Spiel höchstens einmal).
  defp kind_games(rows) do
    rows
    |> Enum.group_by(& &1.kind, & &1.games)
    |> Enum.map(fn {_kind, games} -> Enum.sum(games) end)
    |> Enum.max(fn -> 0 end)
  end

  @doc """
  Übersetzt einen Store-Key (`Meta.BuildStat`) ins Key-Format von `Builds.Analysis`
  (siehe `Meta.BuildRow`); `nil` bei unbrauchbarem Key.
  """
  @spec parse_key(BuildStat.kind(), String.t()) :: term() | nil
  def parse_key(kind, key) when kind in [:first_item, :keystone], do: parse_int(key)

  # Nur vollständige Kerne (3 fertige Items); kürzere stammen aus früh beendeten Spielen.
  def parse_key(:core, key) do
    case key |> String.split("-") |> Enum.map(&parse_int/1) do
      [a, b, c] = ids when is_integer(a) and is_integer(b) and is_integer(c) -> ids
      _ -> nil
    end
  end

  def parse_key(:spells, key) do
    case key |> String.split("-") |> Enum.map(&parse_int/1) do
      [a, b] when is_integer(a) and is_integer(b) -> Enum.sort([a, b])
      _ -> nil
    end
  end

  def parse_key(:skill_order, key) do
    skills = String.split(key, ">")
    if skills != [] and Enum.all?(skills, &(&1 in ~w(Q W E))), do: skills
  end

  def parse_key(_kind, _key), do: nil

  defp parse_int(value) do
    case Integer.parse(value) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  # ---------------------------------------------------------------------------
  # Schadensprofile
  # ---------------------------------------------------------------------------

  @doc """
  Schadensprofile aller Champions über alle Rollen, Schlüssel = Champion-ID in
  Kleinbuchstaben. `rows` = alle Champion-Zeilen (Patches aus `query_patches/1`). Die
  Patch-Regel gilt je Champion; Champions ohne Schaden fehlen.
  """
  @spec damage_shares(summary(), [ChampionStat.t()]) :: %{optional(String.t()) => DamageShare.t()}
  def damage_shares(summary, rows) do
    rows
    |> tier_rows()
    |> Enum.group_by(&String.downcase(&1.champion))
    |> Enum.flat_map(fn {key, [first | _] = champion_rows} ->
      with {patches, [_ | _] = selected} <-
             select(summary, champion_rows, @min_champion_games),
           games = Enum.sum_by(selected, & &1.games),
           shares =
             damage(
               Enum.sum_by(selected, & &1.physical_share),
               Enum.sum_by(selected, & &1.magic_share),
               Enum.sum_by(selected, & &1.true_share)
             ),
           true <- games > 0 and shares.physical + shares.magic + shares.true_damage > 0 do
        [
          {key,
           %DamageShare{
             champion: first.champion,
             physical: shares.physical,
             magic: shares.magic,
             true_damage: shares.true_damage,
             games: games,
             patches: patches
           }}
        ]
      else
        _ -> []
      end
    end)
    |> Map.new()
  end

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  defp patches(summary) do
    summary
    |> Enum.filter(&(&1.tier in @tiers and &1.games > 0))
    |> Enum.map(& &1.patch)
    |> MetaCore.sort_patches()
  end

  defp total_games(summary, patches) do
    summary
    |> Enum.filter(&(&1.tier in @tiers and &1.patch in patches))
    |> Enum.sum_by(& &1.games)
  end

  defp tier_rows(rows), do: Enum.filter(rows, &(&1.tier in @tiers))

  # Patch-Auswahl nach `Meta.Core.patches_for/3`: {patches, rows in diesen Patches}.
  defp select(summary, rows, min_games, games_fun \\ &sum_games/1) do
    all = patches(summary)

    in_current =
      case all do
        [current | _] -> rows |> Enum.filter(&(&1.patch == current)) |> games_fun.()
        [] -> 0
      end

    patches = MetaCore.patches_for(all, in_current, min_games)
    {patches, Enum.filter(rows, &(&1.patch in patches))}
  end

  defp sum_games(rows), do: Enum.sum_by(rows, & &1.games)

  defp pick_role(_rows, role) when is_binary(role) and role != "", do: role

  defp pick_role(rows, _role) do
    rows
    |> Enum.group_by(& &1.role, & &1.games)
    |> Enum.map(fn {role, games} -> {role, Enum.sum(games)} end)
    |> Enum.filter(fn {_role, games} -> games > 0 end)
    |> Enum.sort_by(fn {role, games} -> {-games, role} end)
    |> case do
      [{role, _} | _] -> role
      [] -> nil
    end
  end

  defp source(patches, games, min_games) do
    %Source{
      patches: patches,
      tiers: @tiers,
      games: games,
      min_games: min_games,
      low_sample?: games < min_games
    }
  end

  defp strength(_win_rate, %Source{low_sample?: true}), do: nil
  defp strength(win_rate, _source) when win_rate >= @strong_win_rate, do: :strong
  defp strength(win_rate, _source) when win_rate <= @weak_win_rate, do: :weak
  defp strength(_win_rate, _source), do: :average

  defp damage(physical, magic, true_damage) do
    case physical + magic + true_damage do
      total when total > 0 ->
        %{physical: physical / total, magic: magic / total, true_damage: true_damage / total}

      _ ->
        %{physical: 0.0, magic: 0.0, true_damage: 0.0}
    end
  end

  # Gleiche Schreibweise für alle Zeilen, damit `Meta.Core.sum_*` sie zusammenfasst.
  defp normalize(rows, champion), do: Enum.map(rows, &%{&1 | champion: champion})

  defp same?(a, b) when is_binary(a) and is_binary(b),
    do: String.downcase(a) == String.downcase(b)

  defp same?(_a, _b), do: false

  defp percent(_part, 0), do: nil
  defp percent(part, total), do: Float.round(part / total * 100, 1)

  defp avg(_sum, 0), do: nil
  defp avg(sum, games), do: Float.round(sum / games, 1)

  defp round1(value), do: Float.round(value * 1.0, 1)
end
