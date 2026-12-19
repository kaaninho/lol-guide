defmodule ElixirLolCode.Builds.Core do
  @moduledoc """
  Functional Core der Build-Analyse. Nur reine Funktionen.

  1. Ableitung: `PlayerGame` (eigene Sicht, liefert Champion, Lane-Gegner, Position, Sieg,
     Patch) + Roh-Match (Items, `perks`, Zauber) + Roh-Timeline (`ITEM_PURCHASED`,
     `ITEM_UNDO`, `SKILL_LEVEL_UP`) → `Builds.PlayerBuild`. Remakes werden nicht abgeleitet.
  2. Auswertung: `PlayerBuild`s eines Champions (optional gegen einen Gegner-Champion)
     → `Builds.Analysis` mit `Insights.Row`s.
  3. Meta-Vergleich: `Meta.BuildsView` (Silber/Gold) → dieselben Abschnitte als
     `Insights.Row`s plus Nachschlage-Map je Key (`meta_sections/2`).
  """

  alias ElixirLolCode.Builds.{Analysis, PlayerBuild}
  alias ElixirLolCode.Insights.Core, as: InsightsCore
  alias ElixirLolCode.Insights.Row
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Meta.{BuildRow, BuildsView}

  @skill_keys %{1 => "Q", 2 => "W", 3 => "E", 4 => "R"}
  @basic_skills ["Q", "W", "E"]
  @basic_skill_max_rank 5
  @core_size 3

  # ---------------------------------------------------------------------------
  # Ableitung
  # ---------------------------------------------------------------------------

  @doc """
  Spiele, deren Build noch fehlt: ohne Remakes und ohne schon abgeleitete Match-IDs.
  Reihenfolge bleibt erhalten.
  """
  @spec missing_games([PlayerGame.t()], MapSet.t(String.t()) | [String.t()]) :: [PlayerGame.t()]
  def missing_games(games, derived_ids) do
    derived = MapSet.new(derived_ids)
    Enum.reject(games, &(&1.remake == true or MapSet.member?(derived, &1.match_id)))
  end

  @doc """
  Leitet die Builds für mehrere Spiele ab. `raw_matches`/`raw_timelines` sind
  `%{match_id => raw}`; Spiele ohne Roh-Match, Remakes und unbrauchbare Matches fehlen
  im Ergebnis, eine fehlende Timeline ergibt leere Kauf- und Skill-Listen.
  """
  @spec derive_all([PlayerGame.t()], map(), map()) :: [PlayerBuild.t()]
  def derive_all(games, raw_matches, raw_timelines) do
    for game <- games,
        raw_match = Map.get(raw_matches, game.match_id),
        {:ok, build} <- [derive(game, raw_match, Map.get(raw_timelines, game.match_id))],
        do: build
  end

  @doc "Leitet den Build eines Spielers aus Roh-Match und (optional) Roh-Timeline ab."
  @spec derive(PlayerGame.t(), map() | nil, map() | nil) ::
          {:ok, PlayerBuild.t()} | {:error, :remake | :invalid_match}
  def derive(%PlayerGame{remake: true}, _raw_match, _raw_timeline), do: {:error, :remake}

  def derive(%PlayerGame{} = game, raw_match, raw_timeline) do
    with participants when is_list(participants) <-
           get_in_map(raw_match, ["info", "participants"]),
         %{} = participant <- Enum.find(participants, &(is_map(&1) and &1["puuid"] == game.puuid)) do
      if participant["gameEndedInEarlySurrender"] == true do
        {:error, :remake}
      else
        events = timeline_events(raw_timeline, participant_id(raw_timeline, participant))

        {:ok,
         %PlayerBuild{
           match_id: game.match_id,
           puuid: game.puuid,
           champion_name: game.champion_name,
           opponent_champion_name: game.opponent_champion_name,
           team_position: game.team_position,
           win: game.win,
           patch: game.patch,
           ended_at: game.ended_at,
           items: final_items(participant),
           item_purchases: item_purchases(events),
           summoner_spells: summoner_spells(participant),
           skill_order: skill_order(events)
         }
         |> Map.merge(runes(participant))}
      end
    else
      _ -> {:error, :invalid_match}
    end
  end

  defp final_items(participant) do
    for slot <- 0..5,
        item = participant["item#{slot}"],
        is_integer(item) and item > 0,
        do: item
  end

  defp summoner_spells(participant) do
    for key <- ["summoner1Id", "summoner2Id"],
        spell = participant[key],
        is_integer(spell) and spell > 0,
        do: spell
  end

  defp runes(participant) do
    styles = get_in_map(participant, ["perks", "styles"])
    styles = if is_list(styles), do: Enum.filter(styles, &is_map/1), else: []
    primary = Enum.find(styles, &(&1["description"] == "primaryStyle")) || Enum.at(styles, 0)
    secondary = Enum.find(styles, &(&1["description"] == "subStyle")) || Enum.at(styles, 1)

    keystone =
      case primary && primary["selections"] do
        [%{"perk" => perk} | _] when is_integer(perk) -> perk
        _ -> nil
      end

    %{
      keystone: keystone,
      primary_style: integer_or_nil(primary && primary["style"]),
      secondary_style: integer_or_nil(secondary && secondary["style"])
    }
  end

  # Teilnehmer-ID in der Timeline: über die PUUID, sonst die participantId aus dem Match.
  defp participant_id(raw_timeline, participant) do
    timeline_participants = get_in_map(raw_timeline, ["info", "participants"])

    puuid = participant["puuid"]

    from_timeline =
      if is_list(timeline_participants) do
        Enum.find_value(timeline_participants, fn
          %{"puuid" => ^puuid, "participantId" => id} -> id
          _ -> nil
        end)
      end

    from_timeline || participant["participantId"]
  end

  defp timeline_events(_raw_timeline, nil), do: []

  defp timeline_events(raw_timeline, participant_id) do
    case get_in_map(raw_timeline, ["info", "frames"]) do
      frames when is_list(frames) ->
        frames
        |> Enum.flat_map(fn
          %{"events" => events} when is_list(events) -> events
          _ -> []
        end)
        |> Enum.filter(&(is_map(&1) and &1["participantId"] == participant_id))
        |> Enum.with_index()
        |> Enum.sort_by(fn {event, index} -> {timestamp(event), index} end)
        |> Enum.map(&elem(&1, 0))

      _ ->
        []
    end
  end

  defp timestamp(%{"timestamp" => ts}) when is_number(ts), do: ts
  defp timestamp(_event), do: 0

  # Käufe in Reihenfolge; ITEM_UNDO mit beforeId nimmt den letzten Kauf dieses Items zurück
  # (beforeId 0 = Verkauf rückgängig → kein Kauf).
  defp item_purchases(events) do
    events
    |> Enum.reduce([], fn
      %{"type" => "ITEM_PURCHASED", "itemId" => item}, acc when is_integer(item) and item > 0 ->
        [item | acc]

      %{"type" => "ITEM_UNDO", "beforeId" => item}, acc when is_integer(item) and item > 0 ->
        List.delete(acc, item)

      _event, acc ->
        acc
    end)
    |> Enum.reverse()
  end

  defp skill_order(events) do
    for %{"type" => "SKILL_LEVEL_UP", "skillSlot" => slot} = event <- events,
        Map.get(event, "levelUpType", "NORMAL") != "EVOLVE",
        key = @skill_keys[slot],
        do: key
  end

  @doc """
  Max-Reihenfolge der Grundfähigkeiten aus der Skill-Reihenfolge, z. B. `["Q", "E", "W"]`.
  Zuerst die Fähigkeit, die zuerst Rang #{@basic_skill_max_rank} erreicht; nicht maximierte
  danach nach Punkten (mehr zuerst), bei Gleichstand wer den Stand früher erreicht hat.
  Fähigkeiten ohne Punkt fehlen; ohne Skillpunkte → `[]`.
  """
  @spec skill_max_order([PlayerBuild.skill()]) :: [PlayerBuild.skill()]
  def skill_max_order(skill_order) do
    indexed = Enum.with_index(skill_order)

    @basic_skills
    |> Enum.map(fn skill ->
      indices = for {^skill, index} <- indexed, do: index
      maxed_at = Enum.at(indices, @basic_skill_max_rank - 1)
      {skill, length(indices), maxed_at, List.last(indices)}
    end)
    |> Enum.filter(fn {_skill, points, _maxed_at, _last} -> points > 0 end)
    |> Enum.sort_by(fn {_skill, points, maxed_at, last} ->
      {if(maxed_at, do: 0, else: 1), maxed_at || 0, -points, last}
    end)
    |> Enum.map(&elem(&1, 0))
  end

  # ---------------------------------------------------------------------------
  # Auswertung
  # ---------------------------------------------------------------------------

  @doc """
  Eigene Champions mit Builds: `[{champion_id, spiele}]`, meistgespielt zuerst
  (bei Gleichstand nach ID).
  """
  @spec champions([PlayerBuild.t()]) :: [{String.t(), pos_integer()}]
  def champions(builds), do: count_by(builds, & &1.champion_name)

  @doc "Lane-Gegner eines eigenen Champions: `[{champion_id, spiele}]`, häufigste zuerst."
  @spec opponents([PlayerBuild.t()], String.t()) :: [{String.t(), pos_integer()}]
  def opponents(builds, champion) do
    builds
    |> Enum.filter(&(&1.champion_name == champion))
    |> count_by(& &1.opponent_champion_name)
  end

  defp count_by(builds, fun) do
    builds
    |> Enum.map(fun)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.frequencies()
    |> Enum.sort_by(fn {id, games} -> {-games, id} end)
  end

  @doc """
  Data-Dragon-Version für Bilder und statische Daten aus dem neuesten Patch der Builds
  ("16.24" → "16.24.1"); ohne verwertbaren Patch `fallback`.
  """
  @spec ddragon_version([PlayerBuild.t()], String.t()) :: String.t()
  def ddragon_version(builds, fallback) do
    builds
    |> Enum.map(&parse_patch(&1.patch))
    |> Enum.reject(&is_nil/1)
    |> Enum.max(fn -> nil end)
    |> case do
      {major, minor} -> "#{major}.#{minor}.1"
      nil -> fallback
    end
  end

  defp parse_patch(patch) when is_binary(patch) do
    with [major, minor | _] <- String.split(patch, "."),
         {major, ""} <- Integer.parse(major),
         {minor, ""} <- Integer.parse(minor) do
      {major, minor}
    else
      _ -> nil
    end
  end

  defp parse_patch(_patch), do: nil

  @doc """
  Fertige Items eines Builds in Kaufreihenfolge (jedes Item einmal), laut Item-Katalog
  `%{id => %{finished: boolean}}` (siehe `StaticData.Core`). Ohne Katalog → `[]`.
  """
  @spec finished_items(PlayerBuild.t(), map()) :: [non_neg_integer()]
  def finished_items(%PlayerBuild{item_purchases: purchases}, items) do
    purchases
    |> Enum.filter(&match?(%{finished: true}, Map.get(items, &1)))
    |> Enum.uniq()
  end

  @doc """
  Build-Auswertung für einen eigenen Champion (siehe `Builds.Analysis`).

  Optionen:
  - `opponent`: nur Spiele gegen diesen Lane-Gegner-Champion (`nil`/"" = alle)
  - `items`, `runes`, `spells`: Kataloge aus `StaticData.Core` (Namen, fertige Items);
    ohne Item-Katalog bleiben `item_cores`/`first_items` leer
  - `min_games` (Default 3): darunter `low_sample: true`

  Item-Kerne zählen nur Spiele mit mindestens #{@core_size} fertigen Items, „Erstes Item“
  alle Spiele mit mindestens einem; Items und Skills brauchen Timeline-Daten.
  Sortierung jeder Liste: vorsichtige Winrate absteigend, dann Spiele, dann Key.
  """
  @spec analysis([PlayerBuild.t()], String.t(), keyword()) :: Analysis.t()
  def analysis(builds, champion, opts \\ []) do
    opponent = if Keyword.get(opts, :opponent) in [nil, ""], do: nil, else: opts[:opponent]
    items = Keyword.get(opts, :items, %{})
    runes = Keyword.get(opts, :runes, %{})
    spells = Keyword.get(opts, :spells, %{})

    selected =
      Enum.filter(builds, fn build ->
        build.champion_name == champion and
          (is_nil(opponent) or build.opponent_champion_name == opponent)
      end)

    wins = Enum.count(selected, &won?/1)
    finished = Map.new(selected, &{&1.match_id, finished_items(&1, items)})

    %Analysis{
      champion: champion,
      opponent: opponent,
      games: length(selected),
      wins: wins,
      losses: length(selected) - wins,
      win_rate: percent(wins, length(selected)),
      timeline_games: Enum.count(selected, &(&1.item_purchases != [] or &1.skill_order != [])),
      item_cores:
        rows(
          selected,
          opts,
          fn build ->
            case finished[build.match_id] do
              list when length(list) >= @core_size -> Enum.take(list, @core_size)
              _ -> nil
            end
          end,
          &Enum.map_join(&1, " → ", fn id -> item_name(items, id) end)
        ),
      first_items:
        rows(selected, opts, &List.first(finished[&1.match_id]), &item_name(items, &1)),
      keystones: rows(selected, opts, & &1.keystone, &rune_name(runes, &1)),
      rune_trees:
        rows(
          selected,
          opts,
          fn
            %{primary_style: p, secondary_style: s} when is_integer(p) and is_integer(s) -> {p, s}
            _ -> nil
          end,
          fn {p, s} -> rune_name(runes, p) <> " + " <> rune_name(runes, s) end
        ),
      summoner_spells:
        rows(
          selected,
          opts,
          fn
            %{summoner_spells: [_, _] = pair} -> Enum.sort(pair)
            _ -> nil
          end,
          &Enum.map_join(&1, " + ", fn id -> spell_name(spells, id) end)
        ),
      skill_orders:
        rows(
          selected,
          opts,
          fn build ->
            case skill_max_order(build.skill_order) do
              [] -> nil
              order -> order
            end
          end,
          &Enum.join(&1, " > ")
        )
    }
  end

  @doc "Häufigste Rolle (`team_position`) eines eigenen Champions oder `nil`."
  @spec main_role([PlayerBuild.t()], String.t()) :: String.t() | nil
  def main_role(builds, champion) do
    builds
    |> Enum.filter(&(&1.champion_name == champion))
    |> count_by(& &1.team_position)
    |> case do
      [{role, _games} | _] -> role
      [] -> nil
    end
  end

  @doc """
  Meta-Builds (`Meta.BuildsView`) in den Abschnitten der Analyse, `nil` ohne Meta-Daten:
  `%{role, item_cores, first_items, keystones, summoner_spells, skill_orders}`, je Abschnitt
  `%{rows, by_key, source, vs_opponent?}`. `rows` sind `Insights.Row`s (häufigste zuerst,
  `metrics.share` = Anteil in Prozent), `by_key` dieselben Rows je Key für den Vergleich mit
  eigenen Zeilen. Item-Kerne und Keystones stammen aus den Spielen gegen den gewählten
  Gegner, wenn es dort genug gibt (`vs_opponent?`), sonst aus allen Spielen.
  Optionen: `items`, `runes`, `spells` (Kataloge für die Namen).
  """
  @spec meta_sections(BuildsView.t() | nil, keyword()) :: map() | nil
  def meta_sections(nil, _opts), do: nil

  def meta_sections(%BuildsView{} = view, opts) do
    items = Keyword.get(opts, :items, %{})
    runes = Keyword.get(opts, :runes, %{})
    spells = Keyword.get(opts, :spells, %{})

    %{
      role: view.role,
      item_cores:
        meta_section(
          view,
          :core,
          true,
          &Enum.map_join(&1, " → ", fn id -> item_name(items, id) end)
        ),
      first_items: meta_section(view, :first_item, false, &item_name(items, &1)),
      keystones: meta_section(view, :keystone, true, &rune_name(runes, &1)),
      summoner_spells:
        meta_section(
          view,
          :spells,
          false,
          &Enum.map_join(&1, " + ", fn id -> spell_name(spells, id) end)
        ),
      skill_orders: meta_section(view, :skill_order, false, &Enum.join(&1, " > "))
    }
  end

  defp meta_section(view, kind, per_opponent?, label_fun) do
    {rows, source, vs?} =
      case view do
        %{opponent_source: %{low_sample?: false} = source, vs_opponent: %{^kind => rows}}
        when per_opponent? ->
          {rows, source, true}

        _ ->
          {Map.get(view.rows, kind, []), view.source, false}
      end

    rows = Enum.map(rows, &meta_row(&1, label_fun))
    %{rows: rows, by_key: Map.new(rows, &{&1.key, &1}), source: source, vs_opponent?: vs?}
  end

  defp meta_row(%BuildRow{} = row, label_fun) do
    %Row{
      key: row.key,
      label: label_fun.(row.key),
      games: row.games,
      wins: row.wins,
      losses: row.games - row.wins,
      win_rate: row.win_rate || 0.0,
      confidence: Float.round(InsightsCore.wilson_lower_bound(row.wins, row.games) * 100, 1),
      low_sample: row.low_sample,
      metrics: %{share: row.share}
    }
  end

  defp rows(builds, opts, key_fun, label_fun) do
    builds
    |> Enum.group_by(key_fun)
    |> Map.delete(nil)
    |> Enum.map(fn {key, group} -> build_row(key, label_fun.(key), group, opts) end)
    |> Enum.sort_by(&{-&1.confidence, -&1.games, &1.key})
  end

  defp build_row(key, label, group, opts) do
    games = length(group)
    wins = Enum.count(group, &won?/1)

    %Row{
      key: key,
      label: label,
      games: games,
      wins: wins,
      losses: games - wins,
      win_rate: percent(wins, games),
      confidence: Float.round(InsightsCore.wilson_lower_bound(wins, games) * 100, 1),
      low_sample: games < Keyword.get(opts, :min_games, 3),
      metrics: %{}
    }
  end

  defp item_name(items, id), do: lookup_name(items, id, "Item")
  defp rune_name(runes, id), do: lookup_name(runes, id, "Rune")
  defp spell_name(spells, id), do: lookup_name(spells, id, "Zauber")

  defp lookup_name(catalog, id, kind) do
    case Map.get(catalog, id) do
      %{name: name} when is_binary(name) -> name
      _ -> "#{kind} #{id}"
    end
  end

  defp won?(build), do: build.win == true

  defp percent(_part, 0), do: 0.0
  defp percent(part, total), do: Float.round(part / total * 100, 1)

  defp integer_or_nil(value) when is_integer(value), do: value
  defp integer_or_nil(_value), do: nil

  defp get_in_map(map, [key | rest]) when is_map(map), do: get_in_map(Map.get(map, key), rest)
  defp get_in_map(value, []), do: value
  defp get_in_map(_value, _keys), do: nil
end
