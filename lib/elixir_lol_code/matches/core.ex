defmodule ElixirLolCode.Matches.Core do
  @moduledoc """
  Functional Core: rohes match-v5-Match (+ optional Timeline) → PlayerGames.

  VERTRAG (Signaturen nicht ändern). Nur reine Funktionen, defensiv gegenüber
  fehlenden Feldern bzw. JSON-`null`.
  """

  alias ElixirLolCode.Matches.PlayerGame

  @minute_10_ms 600_000
  @minute_15_ms 900_000
  # Frames kommen ungefähr minütlich, aber nicht exakt auf die Millisekunde.
  @frame_tolerance_ms 30_000

  @doc """
  Erzeugt für JEDEN Teilnehmer des Matches ein `PlayerGame` (allies/enemies gefüllt,
  Lane-Gegner = Gegner mit gleicher `teamPosition`; Timeline-Diffs bei Minute 10/15
  aus den Frames mit timestamp 600_000 bzw. 900_000 bzw. dem letzten Frame davor).
  `raw_timeline` darf `nil` sein → Timeline-Felder `nil`.
  """
  @spec to_player_games(raw_match :: map(), raw_timeline :: map() | nil, platform :: String.t()) ::
          {:ok, [PlayerGame.t()]} | {:error, :invalid_match}
  def to_player_games(raw_match, raw_timeline, platform) when is_map(raw_match) do
    with info when is_map(info) <- Map.get(raw_match, "info"),
         participants when is_list(participants) <- Map.get(info, "participants"),
         [_ | _] = participants <- Enum.filter(participants, &valid_participant?/1) do
      {:ok, build_games(raw_match, info, participants, raw_timeline, platform)}
    else
      _ -> {:error, :invalid_match}
    end
  end

  def to_player_games(_raw_match, _raw_timeline, _platform), do: {:error, :invalid_match}

  @doc ~s|"16.24.712.3456" → "16.24"; nil/ungültig → nil.|
  @spec patch(String.t() | nil) :: String.t() | nil
  def patch(game_version) when is_binary(game_version) do
    case String.split(game_version, ".") do
      [major, minor | _] ->
        if digits?(major) and digits?(minor), do: major <> "." <> minor, else: nil

      _ ->
        nil
    end
  end

  def patch(_game_version), do: nil

  defp digits?(string), do: Regex.match?(~r/\A\d+\z/, string)

  defp valid_participant?(p), do: is_map(p) and is_binary(Map.get(p, "puuid"))

  # --- Aufbau -------------------------------------------------------------

  defp build_games(raw_match, info, participants, raw_timeline, platform) do
    duration = duration_seconds(info)
    started_at = started_at(info)

    common = %{
      match_id: match_id(raw_match, info),
      platform: platform,
      queue_id: get(info, "queueId", nil),
      patch: patch(get(info, "gameVersion", nil)),
      started_at: started_at,
      ended_at: ended_at(info, started_at, duration),
      duration_seconds: duration
    }

    team_totals = team_totals(participants)
    timeline = parse_timeline(raw_timeline, participants)

    Enum.map(participants, &build_game(&1, participants, common, team_totals, timeline))
  end

  defp build_game(p, participants, common, team_totals, timeline) do
    puuid = Map.get(p, "puuid")
    team_id = get(p, "teamId", nil)
    challenges = get(p, "challenges", %{})
    kills = get(p, "kills", 0)
    assists = get(p, "assists", 0)
    damage = get(p, "totalDamageDealtToChampions", 0)
    totals = Map.get(team_totals, team_id, %{kills: 0, damage: 0})

    {allies, enemies} =
      participants
      |> Enum.reject(&(Map.get(&1, "puuid") == puuid))
      |> Enum.split_with(&(get(&1, "teamId", nil) == team_id))

    opponent = lane_opponent(p, enemies)

    base = %PlayerGame{
      match_id: common.match_id,
      puuid: puuid,
      game_name: game_name(p),
      tag_line: get(p, "riotIdTagline", nil),
      platform: common.platform,
      queue_id: common.queue_id,
      patch: common.patch,
      started_at: common.started_at,
      ended_at: common.ended_at,
      duration_seconds: common.duration_seconds,
      team_id: team_id,
      team_position: get(p, "teamPosition", ""),
      champion_name: get(p, "championName", ""),
      win: get(p, "win", false) == true,
      kills: kills,
      deaths: get(p, "deaths", 0),
      assists: assists,
      cs: get(p, "totalMinionsKilled", 0) + get(p, "neutralMinionsKilled", 0),
      gold: get(p, "goldEarned", 0),
      champion_damage: damage,
      damage_share: rate(get(challenges, "teamDamagePercentage", nil), damage, totals.damage),
      kill_participation:
        rate(get(challenges, "killParticipation", nil), kills + assists, totals.kills),
      vision_score: get(p, "visionScore", 0),
      opponent_puuid: opponent && Map.get(opponent, "puuid"),
      opponent_champion_name: opponent && get(opponent, "championName", ""),
      remake: get(p, "gameEndedInEarlySurrender", false) == true,
      first_blood:
        get(p, "firstBloodKill", false) == true or get(p, "firstBloodAssist", false) == true,
      dragon_takedowns: get(challenges, "dragonTakedowns", 0),
      baron_takedowns: get(challenges, "baronTakedowns", 0),
      herald_takedowns: get(challenges, "riftHeraldTakedowns", 0),
      turret_takedowns: get(challenges, "turretTakedowns", 0),
      allies: Enum.map(allies, &teammate/1),
      enemies: Enum.map(enemies, &teammate/1)
    }

    struct(base, timeline_fields(timeline, puuid, opponent, common.duration_seconds))
  end

  defp game_name(p) do
    case get(p, "riotIdGameName", nil) do
      name when is_binary(name) and name != "" -> name
      _ -> get(p, "summonerName", nil)
    end
  end

  defp teammate(p) do
    %{
      puuid: Map.get(p, "puuid"),
      game_name: game_name(p),
      champion_name: get(p, "championName", ""),
      team_position: get(p, "teamPosition", "")
    }
  end

  defp team_totals(participants) do
    participants
    |> Enum.group_by(&get(&1, "teamId", nil))
    |> Map.new(fn {team_id, members} ->
      {team_id,
       %{
         kills: sum(members, "kills"),
         damage: sum(members, "totalDamageDealtToChampions")
       }}
    end)
  end

  defp sum(members, key), do: members |> Enum.map(&get(&1, key, 0)) |> Enum.sum()

  # Bevorzugt Riots vorberechneten Wert, sonst Anteil an der Team-Summe.
  defp rate(precomputed, _part, _total) when is_number(precomputed), do: precomputed / 1
  defp rate(_precomputed, _part, total) when not is_number(total) or total <= 0, do: nil
  defp rate(_precomputed, part, total), do: part / total

  defp lane_opponent(p, enemies) do
    case get(p, "teamPosition", "") do
      position when is_binary(position) and position != "" ->
        case Enum.filter(enemies, &(get(&1, "teamPosition", "") == position)) do
          [opponent] -> opponent
          _ -> nil
        end

      _ ->
        nil
    end
  end

  # --- Timeline -----------------------------------------------------------

  @empty_timeline_fields %{
    gold_diff_at_10: nil,
    gold_diff_at_15: nil,
    cs_diff_at_10: nil,
    cs_diff_at_15: nil,
    xp_diff_at_10: nil,
    xp_diff_at_15: nil,
    deaths_before_15: nil
  }

  defp parse_timeline(raw_timeline, participants) when is_map(raw_timeline) do
    info = get(raw_timeline, "info", %{})

    case get(info, "frames", nil) do
      frames when is_list(frames) ->
        frames =
          frames
          |> Enum.filter(&(is_map(&1) and is_integer(Map.get(&1, "timestamp"))))
          |> Enum.sort_by(&Map.get(&1, "timestamp"))

        %{frames: frames, ids: participant_ids(info, participants)}

      _ ->
        nil
    end
  end

  defp parse_timeline(_raw_timeline, _participants), do: nil

  # puuid → participantId (Timeline zuerst, Match-Teilnehmer als Fallback).
  defp participant_ids(info, participants) do
    from_match = id_pairs(participants)
    from_timeline = info |> get("participants", []) |> List.wrap() |> id_pairs()
    Map.merge(from_match, from_timeline)
  end

  defp id_pairs(entries) do
    entries
    |> Enum.flat_map(fn
      %{"puuid" => puuid, "participantId" => id} when is_binary(puuid) and is_integer(id) ->
        [{puuid, id}]

      _ ->
        []
    end)
    |> Map.new()
  end

  defp timeline_fields(nil, _puuid, _opponent, _duration), do: @empty_timeline_fields

  defp timeline_fields(timeline, puuid, opponent, duration) do
    my_id = Map.get(timeline.ids, puuid)
    opponent_id = opponent && Map.get(timeline.ids, Map.get(opponent, "puuid"))

    {gold_10, cs_10, xp_10} = diffs_at(timeline, my_id, opponent_id, @minute_10_ms, duration)
    {gold_15, cs_15, xp_15} = diffs_at(timeline, my_id, opponent_id, @minute_15_ms, duration)

    %{
      gold_diff_at_10: gold_10,
      gold_diff_at_15: gold_15,
      cs_diff_at_10: cs_10,
      cs_diff_at_15: cs_15,
      xp_diff_at_10: xp_10,
      xp_diff_at_15: xp_15,
      deaths_before_15: deaths_before(timeline.frames, my_id, @minute_15_ms)
    }
  end

  defp diffs_at(_timeline, my_id, opponent_id, _target, _duration)
       when is_nil(my_id) or is_nil(opponent_id),
       do: {nil, nil, nil}

  defp diffs_at(_timeline, _my_id, _opponent_id, target, duration)
       when duration < div(target, 1000),
       do: {nil, nil, nil}

  defp diffs_at(timeline, my_id, opponent_id, target, _duration) do
    with %{} = frame <- frame_at(timeline.frames, target),
         %{} = mine <- participant_frame(frame, my_id),
         %{} = theirs <- participant_frame(frame, opponent_id) do
      {
        frame_gold(mine) - frame_gold(theirs),
        frame_cs(mine) - frame_cs(theirs),
        frame_xp(mine) - frame_xp(theirs)
      }
    else
      _ -> {nil, nil, nil}
    end
  end

  defp frame_at(frames, target) do
    frames
    |> Enum.take_while(&(Map.get(&1, "timestamp") <= target + @frame_tolerance_ms))
    |> List.last()
  end

  defp participant_frame(frame, id) do
    case Map.get(get(frame, "participantFrames", %{}), Integer.to_string(id)) do
      %{} = pf -> pf
      _ -> nil
    end
  end

  defp frame_gold(pf), do: get(pf, "totalGold", 0)
  defp frame_cs(pf), do: get(pf, "minionsKilled", 0) + get(pf, "jungleMinionsKilled", 0)
  defp frame_xp(pf), do: get(pf, "xp", 0)

  defp deaths_before(_frames, nil, _limit), do: nil

  defp deaths_before(frames, my_id, limit) do
    frames
    |> Enum.flat_map(&List.wrap(get(&1, "events", [])))
    |> Enum.count(fn
      %{"type" => "CHAMPION_KILL", "victimId" => ^my_id, "timestamp" => ts} when is_integer(ts) ->
        ts < limit

      _ ->
        false
    end)
  end

  # --- Zeit / Metadaten ---------------------------------------------------

  defp match_id(raw_match, info) do
    case get(get(raw_match, "metadata", %{}), "matchId", nil) do
      id when is_binary(id) ->
        id

      _ ->
        case {get(info, "platformId", nil), get(info, "gameId", nil)} do
          {platform, game_id} when is_binary(platform) and not is_nil(game_id) ->
            "#{platform}_#{game_id}"

          _ ->
            ""
        end
    end
  end

  # Ältere Matches ohne gameEndTimestamp liefern gameDuration in Millisekunden.
  defp duration_seconds(info) do
    duration =
      case get(info, "gameDuration", 0) do
        value when is_number(value) -> trunc(value)
        _ -> 0
      end

    case get(info, "gameEndTimestamp", nil) do
      nil -> div(duration, 1000)
      _ -> duration
    end
  end

  defp started_at(info) do
    case {get(info, "gameStartTimestamp", nil), get(info, "gameCreation", nil)} do
      {start_ms, _} when is_integer(start_ms) -> from_ms(start_ms)
      {_, created_ms} when is_integer(created_ms) -> from_ms(created_ms)
      _ -> nil
    end
  end

  defp ended_at(info, started_at, duration) do
    case get(info, "gameEndTimestamp", nil) do
      end_ms when is_integer(end_ms) -> from_ms(end_ms)
      _ when is_struct(started_at, DateTime) -> DateTime.add(started_at, duration, :second)
      _ -> nil
    end
  end

  defp from_ms(ms) do
    case DateTime.from_unix(ms, :millisecond) do
      {:ok, datetime} -> datetime
      _ -> nil
    end
  end

  # Wie Map.get/3, behandelt aber auch JSON-null als fehlend.
  defp get(map, key, default) when is_map(map) do
    case Map.get(map, key) do
      nil -> default
      value -> value
    end
  end

  defp get(_not_a_map, _key, default), do: default
end
