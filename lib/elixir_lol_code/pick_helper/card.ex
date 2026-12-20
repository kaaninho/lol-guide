defmodule ElixirLolCode.PickHelper.Card do
  @moduledoc """
  Functional Core der Matchup-Karte des Pick-Helfers (`PickHelper.MatchupCard`): Begründung,
  Notizen, Kern-Build, Lane-Werte, letzte Spiele und Todes-Muster für EINEN Vorschlag.
  Keine IO – alles kommt als Argument (`build/1`).

  ## Regeln

  - **Begründung**: `kind: :pick` → `PickHelper.Core.pick/1` + `Reasons.for_pick/3` (wie in
    der Liste); `kind: :counter` → `Reasons.for_counter/2` aus dem Meta-Duell (ohne Meta-Duell
    wie ein Pool-Vorschlag).
  - **Spiele im Matchup**: eigene Spiele mit `champion` gegen `opponent` in `role` (ohne
    Remakes), für Lane-Werte und „letzte Spiele“ (höchstens #{5}, neueste zuerst).
  - **Kern-Build** (erste passende Stufe): eigener bewährter Kern gegen den Gegner →
    eigener Kern in der Rolle (je höchste vorsichtige Winrate mit ≥ #{3} Spielen,
    `Builds.Core.analysis/3`) → häufigster Meta-Kern gegen den Gegner (wenn dessen Quelle
    nicht dünn ist) → häufigster Meta-Kern allgemein.
  - **Todes-Muster**: alle eigenen Spiele gegen `opponent` in `role` (beliebiger eigener
    Champion), ausgewertet mit `Deaths.Core.analyze/3` – erstes Muster ab 10 Toden.
  """

  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.Deaths.Core, as: DeathsCore
  alias ElixirLolCode.Meta.{BuildsView, MatchupView}
  alias ElixirLolCode.PickHelper.{Core, MatchupCard, Reasons}

  @recent_limit 5
  @min_core_games 3

  @doc """
  Baut die Karte. Eingabe:

  - `kind` (`:pick | :counter`), `champion`, `opponent`, `role`
  - `games`: eigene Spiele (`PlayerGame`), `meta_matchup`: `MatchupView` des Duells oder `nil`
  - `notes`: passende Notizen, `builds`: eigene `PlayerBuild`s des Champions,
    `items`: Item-Katalog (`StaticData.Core`), `meta_builds`: `BuildsView` oder `nil`
  - `game_deaths`: `%{match_id => GameDeaths}` (nur schon abgeleitete), `names`
  """
  @spec build(map()) :: MatchupCard.t()
  def build(%{champion: champion, opponent: opponent} = input) do
    role = input[:role]
    games = input |> Map.get(:games, []) |> Enum.reject(& &1.remake)
    names = Map.get(input, :names, %{})
    meta = input[:meta_matchup]
    in_role = Enum.filter(games, &(&1.team_position == role))

    matchup_games =
      Enum.filter(
        in_role,
        &(same?(&1.champion_name, champion) and same?(&1.opponent_champion_name, opponent))
      )

    lane = Reasons.lane(matchup_games, champion, opponent, role)

    %MatchupCard{
      champion: champion,
      opponent: opponent,
      role: role,
      kind: Map.get(input, :kind, :pick),
      reasons: reasons(input[:kind], in_role, champion, opponent, role, meta, lane, names),
      notes: Map.get(input, :notes, []),
      build: input |> core_build(role) |> with_item_names(Map.get(input, :items, %{})),
      lane: %{own: lane, meta: meta_lane(meta)},
      recent: recent(matchup_games),
      deaths: deaths(in_role, opponent, Map.get(input, :game_deaths, %{}))
    }
  end

  defp reasons(
         :counter,
         in_role,
         champion,
         opponent,
         role,
         %MatchupView{win_rate: rate} = meta,
         _lane,
         names
       )
       when is_number(rate) do
    meta
    |> Core.counter(
      opponent,
      role,
      record(Enum.filter(in_role, &same?(&1.champion_name, champion)))
    )
    |> Reasons.for_counter(names)
  end

  defp reasons(_kind, in_role, champion, opponent, role, meta, lane, names) do
    with_champion = Enum.filter(in_role, &same?(&1.champion_name, champion))

    %{
      champion: champion,
      opponent: opponent,
      role: role,
      versus:
        with_champion |> Enum.filter(&same?(&1.opponent_champion_name, opponent)) |> record(),
      champion_record: record(with_champion),
      baseline: Core.baseline(in_role, role),
      meta: meta
    }
    |> Core.pick()
    |> Core.with_reasons(lane, names)
    |> Map.fetch!(:reasons)
  end

  # -- Kern-Build ---------------------------------------------------------------

  defp core_build(input, role) do
    champion = input.champion
    items = Map.get(input, :items, %{})

    own =
      input
      |> Map.get(:builds, [])
      |> Enum.filter(
        &(same?(&1.champion_name, champion) and (is_nil(role) or &1.team_position == role))
      )
      |> Enum.map(&%{&1 | champion_name: champion})

    own_core(own, champion, input.opponent, items, :own_matchup) ||
      own_core(own, champion, nil, items, :own) ||
      meta_core(input[:meta_builds])
  end

  # Item-Namen (Data Dragon, deutsch) für Tooltips; ohne Katalog-Eintrag „Item <ID>“.
  defp with_item_names(nil, _items), do: nil

  defp with_item_names(build, items) do
    Map.put(build, :item_names, Enum.map(build.items, &item_name(items, &1)))
  end

  defp item_name(items, id) do
    case Map.get(items, id) do
      %{name: name} when is_binary(name) -> name
      _ -> "Item #{id}"
    end
  end

  defp own_core([], _champion, _opponent, _items, _source), do: nil

  defp own_core(builds, champion, opponent, items, source) do
    builds =
      if opponent,
        do: Enum.filter(builds, &same?(&1.opponent_champion_name, opponent)),
        else: builds

    builds =
      Enum.map(builds, &%{&1 | opponent_champion_name: opponent || &1.opponent_champion_name})

    builds
    |> BuildsCore.analysis(champion, opponent: opponent, items: items, min_games: @min_core_games)
    |> Map.fetch!(:item_cores)
    |> Enum.find(&(not &1.low_sample))
    |> case do
      nil -> nil
      row -> %{items: row.key, source: source, games: row.games, win_rate: row.win_rate}
    end
  end

  defp meta_core(%BuildsView{} = view) do
    vs_rows =
      case view do
        %{opponent_source: %{low_sample?: false}, vs_opponent: %{core: rows}} -> rows
        _ -> []
      end

    cond do
      row = first_row(vs_rows) -> meta_row(row, :meta_matchup)
      row = first_row(Map.get(view.rows, :core, [])) -> meta_row(row, :meta)
      true -> nil
    end
  end

  defp meta_core(_view), do: nil

  defp first_row(rows), do: Enum.find(rows, &(not &1.low_sample)) || List.first(rows)

  defp meta_row(row, source),
    do: %{items: row.key, source: source, games: row.games, win_rate: row.win_rate}

  # -- Lane, Spiele, Tode ---------------------------------------------------------

  defp meta_lane(%MatchupView{} = view) do
    %{
      gold_15: view.gold.at_15 && round(view.gold.at_15),
      gold_15_games: view.timeline_games.at_15,
      cs_10: view.cs.at_10 && Float.round(view.cs.at_10 * 1.0, 1),
      cs_10_games: view.timeline_games.at_10
    }
  end

  defp meta_lane(_view), do: nil

  defp recent(games) do
    games
    |> Enum.sort_by(&{started(&1), &1.match_id}, :desc)
    |> Enum.take(@recent_limit)
    |> Enum.map(
      &Map.take(&1, [
        :match_id,
        :started_at,
        :win,
        :kills,
        :deaths,
        :assists,
        :gold_diff_at_15,
        :cs_diff_at_10
      ])
    )
  end

  defp started(%{started_at: %DateTime{} = at}), do: DateTime.to_unix(at)
  defp started(_game), do: 0

  defp deaths(in_role, opponent, game_deaths) do
    analysis =
      in_role
      |> Enum.filter(&same?(&1.opponent_champion_name, opponent))
      |> DeathsCore.analyze(game_deaths)

    %{
      pattern: List.first(analysis.patterns),
      deaths: analysis.deaths_total,
      games: analysis.games
    }
  end

  defp record(games), do: {Enum.count(games, & &1.win), length(games)}

  defp same?(a, b) when is_binary(a) and is_binary(b),
    do: String.downcase(a) == String.downcase(b)

  defp same?(_a, _b), do: false
end
