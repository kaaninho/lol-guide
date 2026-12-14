defmodule ElixirLolCode.Builds.Core do
  @moduledoc """
  Functional Core der Build-Analyse. Nur reine Funktionen.

  1. Ableitung: `PlayerGame` (eigene Sicht, liefert Champion, Lane-Gegner, Position, Sieg,
     Patch) + Roh-Match (Items, `perks`, Zauber) + Roh-Timeline (`ITEM_PURCHASED`,
     `ITEM_UNDO`, `SKILL_LEVEL_UP`) → `Builds.PlayerBuild`. Remakes werden nicht abgeleitet.
  2. Auswertung: `PlayerBuild`s eines Champions (optional gegen einen Gegner-Champion)
     → `Builds.Analysis` mit `Insights.Row`s.
  """

  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.Matches.PlayerGame

  @skill_keys %{1 => "Q", 2 => "W", 3 => "E", 4 => "R"}
  @basic_skills ["Q", "W", "E"]
  @basic_skill_max_rank 5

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

  defp integer_or_nil(value) when is_integer(value), do: value
  defp integer_or_nil(_value), do: nil

  defp get_in_map(map, [key | rest]) when is_map(map), do: get_in_map(Map.get(map, key), rest)
  defp get_in_map(value, []), do: value
  defp get_in_map(_value, _keys), do: nil
end
