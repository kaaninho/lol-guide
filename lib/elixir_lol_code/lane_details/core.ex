defmodule ElixirLolCode.LaneDetails.Core do
  @moduledoc """
  Functional Core der Lane-Phase-Analyse (Minute 1–15). Nur reine Funktionen.

  Ableitung: `PlayerGame` (liefert Lane-Gegner, Rolle, Sieg, Patch – bestimmt von
  `Matches.Core`) + Roh-Timeline (match-v5) → `LaneGame`.
  """

  alias ElixirLolCode.LaneDetails.LaneGame
  alias ElixirLolCode.Matches.PlayerGame

  @lane_minutes 1..15
  @lane_end_ms 900_000
  # Frames kommen ungefähr minütlich (z. B. 60_023 ms); ein Frame zählt für Minute m,
  # wenn er höchstens so weit von m:00 entfernt liegt.
  @frame_tolerance_ms 30_000

  @type skip_reason :: :remake | :no_opponent | :no_timeline | :invalid_timeline

  # --- Ableitung ------------------------------------------------------------

  @doc """
  Braucht dieses Spiel eine Timeline-Ableitung? `false` für Remakes und Spiele ohne
  Lane-Gegner – die werden ohne Timeline übersprungen.
  """
  @spec derivable?(PlayerGame.t()) :: boolean()
  def derivable?(%PlayerGame{remake: true}), do: false
  def derivable?(%PlayerGame{opponent_puuid: opponent}) when is_binary(opponent), do: true
  def derivable?(%PlayerGame{}), do: false

  @doc """
  Leitet die Lane-Phase eines Spiels ab. Remakes, Spiele ohne Lane-Gegner und ohne
  (brauchbare) Timeline werden mit Grund übersprungen.
  """
  @spec derive(PlayerGame.t(), map() | nil) :: {:ok, LaneGame.t()} | {:skip, skip_reason()}
  def derive(%PlayerGame{remake: true}, _raw_timeline), do: {:skip, :remake}

  def derive(%PlayerGame{} = game, raw_timeline) do
    cond do
      not derivable?(game) -> {:skip, :no_opponent}
      not is_map(raw_timeline) -> {:skip, :no_timeline}
      true -> derive_from_timeline(game, raw_timeline)
    end
  end

  defp derive_from_timeline(game, raw_timeline) do
    info = get(raw_timeline, "info", %{})
    ids = participant_ids(raw_timeline, info)
    my_id = Map.get(ids, game.puuid)
    opponent_id = Map.get(ids, game.opponent_puuid)

    with frames when is_list(frames) <- get(info, "frames", nil),
         true <- is_integer(my_id) and is_integer(opponent_id) do
      frames = valid_frames(frames)
      champions = champions_by_id(game, ids)
      events = champion_kills(frames)

      {:ok,
       %LaneGame{
         match_id: game.match_id,
         puuid: game.puuid,
         champion_name: game.champion_name,
         opponent_champion_name: game.opponent_champion_name,
         team_position: game.team_position,
         patch: game.patch,
         ended_at: game.ended_at,
         win: game.win == true,
         minutes: Enum.map(@lane_minutes, &minute(&1, frames, my_id, opponent_id, game)),
         deaths:
           events |> Enum.filter(&(&1["victimId"] == my_id)) |> Enum.map(&death(&1, champions)),
         kills:
           events |> Enum.filter(&(&1["killerId"] == my_id)) |> Enum.map(&kill(&1, champions))
       }}
    else
      _ -> {:skip, :invalid_timeline}
    end
  end

  # puuid → participantId: info.participants, sonst metadata.participants (Index + 1).
  defp participant_ids(raw_timeline, info) do
    from_metadata =
      raw_timeline
      |> get("metadata", %{})
      |> get("participants", [])
      |> List.wrap()
      |> Enum.with_index(1)
      |> Enum.flat_map(fn
        {puuid, id} when is_binary(puuid) -> [{puuid, id}]
        _ -> []
      end)
      |> Map.new()

    from_info =
      info
      |> get("participants", [])
      |> List.wrap()
      |> Enum.flat_map(fn
        %{"puuid" => puuid, "participantId" => id} when is_binary(puuid) and is_integer(id) ->
          [{puuid, id}]

        _ ->
          []
      end)
      |> Map.new()

    Map.merge(from_metadata, from_info)
  end

  # participantId → Champion (aus dem PlayerGame: ich + allies + enemies).
  defp champions_by_id(game, ids) do
    by_puuid =
      [%{puuid: game.puuid, champion_name: game.champion_name} | game.allies ++ game.enemies]
      |> Map.new(&{&1.puuid, &1.champion_name})

    Map.new(ids, fn {puuid, id} -> {id, Map.get(by_puuid, puuid)} end)
  end

  defp valid_frames(frames) do
    frames
    |> Enum.filter(&(is_map(&1) and is_integer(Map.get(&1, "timestamp"))))
    |> Enum.sort_by(&Map.get(&1, "timestamp"))
  end

  defp minute(m, frames, my_id, opponent_id, game) do
    target = m * 60_000

    frame =
      if (game.duration_seconds || 0) >= m * 60 do
        frames
        |> Enum.filter(&(abs(&1["timestamp"] - target) <= @frame_tolerance_ms))
        |> Enum.min_by(&abs(&1["timestamp"] - target), fn -> nil end)
      end

    mine = frame && participant_frame(frame, my_id)
    theirs = frame && participant_frame(frame, opponent_id)

    %{
      minute: m,
      gold: value(mine, &frame_gold/1),
      cs: value(mine, &frame_cs/1),
      xp: value(mine, &frame_xp/1),
      gold_diff: diff(mine, theirs, &frame_gold/1),
      cs_diff: diff(mine, theirs, &frame_cs/1),
      xp_diff: diff(mine, theirs, &frame_xp/1)
    }
  end

  defp participant_frame(frame, id) do
    case Map.get(get(frame, "participantFrames", %{}), Integer.to_string(id)) do
      %{} = pf -> pf
      _ -> nil
    end
  end

  defp value(nil, _fun), do: nil
  defp value(pf, fun), do: fun.(pf)

  defp diff(mine, theirs, _fun) when is_nil(mine) or is_nil(theirs), do: nil
  defp diff(mine, theirs, fun), do: fun.(mine) - fun.(theirs)

  defp frame_gold(pf), do: get(pf, "totalGold", 0)
  defp frame_cs(pf), do: get(pf, "minionsKilled", 0) + get(pf, "jungleMinionsKilled", 0)
  defp frame_xp(pf), do: get(pf, "xp", 0)

  defp champion_kills(frames) do
    frames
    |> Enum.flat_map(&List.wrap(get(&1, "events", [])))
    |> Enum.filter(fn
      %{"type" => "CHAMPION_KILL", "timestamp" => ts} when is_integer(ts) -> ts < @lane_end_ms
      _ -> false
    end)
    |> Enum.sort_by(& &1["timestamp"])
  end

  defp death(event, champions) do
    killer = get(event, "killerId", 0)
    assists = event |> get("assistingParticipantIds", []) |> List.wrap()
    {x, y} = position(event)

    %{
      at_ms: event["timestamp"],
      x: x,
      y: y,
      killer_champion: Map.get(champions, killer),
      participants: if(is_integer(killer) and killer > 0, do: 1, else: 0) + length(assists)
    }
  end

  defp kill(event, champions) do
    {x, y} = position(event)

    %{
      at_ms: event["timestamp"],
      x: x,
      y: y,
      victim_champion: Map.get(champions, get(event, "victimId", nil))
    }
  end

  defp position(event) do
    case get(event, "position", nil) do
      %{"x" => x, "y" => y} when is_number(x) and is_number(y) -> {trunc(x), trunc(y)}
      _ -> {nil, nil}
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
