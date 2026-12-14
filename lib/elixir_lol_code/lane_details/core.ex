defmodule ElixirLolCode.LaneDetails.Core do
  @moduledoc """
  Functional Core der Lane-Phase-Analyse (Minute 1–15). Nur reine Funktionen.

  Ableitung: `PlayerGame` (liefert Lane-Gegner, Rolle, Sieg, Patch – bestimmt von
  `Matches.Core`) + Roh-Timeline (match-v5) → `LaneGame`.

  Aggregation: `champions/2`, `opponents/3` (Auswahllisten) und `analyze/2`
  (Ø-Diff-Kurven, Tode nach Minuten, Tod-Positionen, Gank-Anteil, Tipps).

  ## Tipps (regelbasiert)

  Tipps gibt es nur ab 5 Spielen in der Auswahl (`@min_games`); Kurvenpunkte zählen
  nur, wenn mindestens so viele Spiele Daten für diese Minute haben. Regeln:

  - `:death_window` – ab 4 Toden vor 15:00 (`@min_deaths`): das 2-Minuten-Fenster mit
    den meisten Toden, wenn es mindestens 3 Tode und mindestens 40 % aller Tode enthält.
  - `:gold_behind` – die früheste Minute, ab der die Ø-Gold-Diff in ALLEN folgenden
    verlässlichen Minuten ≤ -150 liegt.
  - `:gold_ahead` – Ø-Gold-Diff in der letzten verlässlichen Minute ≥ +300
    (nur, wenn `:gold_behind` nicht greift).
  - `:cs_behind` – Ø-CS-Diff bei Minute 10 ≤ -8.
  - `:ganks` – ab 4 Toden: mindestens 50 % der Tode mit ≥ 2 beteiligten Gegnern.
  - `:many_deaths` – Ø mindestens 1,5 Tode vor 15:00 pro Spiel.
  """

  alias ElixirLolCode.Champions.Core, as: ChampionsCore
  alias ElixirLolCode.LaneDetails.{Analysis, LaneGame}
  alias ElixirLolCode.Matches.PlayerGame

  @lane_minutes 1..15
  @lane_end_ms 900_000
  # Frames kommen ungefähr minütlich (z. B. 60_023 ms); ein Frame zählt für Minute m,
  # wenn er höchstens so weit von m:00 entfernt liegt.
  @frame_tolerance_ms 30_000

  @min_games 5
  @min_deaths 4
  @window_minutes 2
  @window_min_deaths 3
  @window_min_share 40
  @gold_behind -150
  @gold_ahead 300
  @cs_behind_at_10 -8
  @gank_min_share 50
  @many_deaths 1.5
  @metrics [gold: :gold_diff, cs: :cs_diff, xp: :xp_diff]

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

  # --- Aggregation ----------------------------------------------------------

  @type option :: %{
          key: String.t(),
          label: String.t(),
          games: pos_integer(),
          wins: non_neg_integer()
        }

  @doc """
  Eigene Champions mit Anzahl Spielen/Siegen, meistgespielt zuerst (bei Gleichstand
  nach Anzeigename). `names`: Champion-Anzeigenamen (`Champions.names/0`).
  """
  @spec champions([LaneGame.t()], map()) :: [option()]
  def champions(lane_games, names \\ %{}) do
    options(lane_games, & &1.champion_name, names)
  end

  @doc "Lane-Gegner des eigenen Champions `champion` (Sortierung wie `champions/2`)."
  @spec opponents([LaneGame.t()], String.t() | nil, map()) :: [option()]
  def opponents(lane_games, champion, names \\ %{}) do
    lane_games
    |> filter(champion, nil)
    |> options(& &1.opponent_champion_name, names)
  end

  defp options(lane_games, key_fun, names) do
    lane_games
    |> Enum.group_by(key_fun)
    |> Enum.map(fn {key, group} ->
      %{
        key: key,
        label: ChampionsCore.display_name(names, key) || key,
        games: length(group),
        wins: Enum.count(group, & &1.win)
      }
    end)
    |> Enum.sort_by(&{-&1.games, &1.label})
  end

  @doc """
  Lane-Phase einer Auswahl. Optionen: `champion` (eigener Champion, `nil` = alle),
  `opponent` (Lane-Gegner, `nil` = alle), `champion_names` (Anzeigenamen für Tipps).
  """
  @spec analyze([LaneGame.t()], keyword()) :: Analysis.t()
  def analyze(lane_games, opts \\ []) do
    champion = blank_to_nil(Keyword.get(opts, :champion))
    opponent = blank_to_nil(Keyword.get(opts, :opponent))
    names = Keyword.get(opts, :champion_names, %{})
    games = filter(lane_games, champion, opponent)

    deaths =
      Enum.flat_map(games, fn game ->
        Enum.map(game.deaths, &Map.put(&1, :match_id, game.match_id))
      end)

    deaths_total = length(deaths)
    ganked = Enum.count(deaths, &(&1.participants >= 2))

    analysis = %Analysis{
      games: length(games),
      wins: Enum.count(games, & &1.win),
      curves: Map.new(@metrics, fn {metric, key} -> {metric, curve(games, key)} end),
      deaths_by_minute: deaths_by_minute(deaths),
      deaths: deaths,
      deaths_total: deaths_total,
      ganked_deaths: ganked,
      gank_share: percent(ganked, deaths_total),
      avg_deaths: if(games == [], do: nil, else: Float.round(deaths_total / length(games), 2)),
      kills_total: games |> Enum.map(&length(&1.kills)) |> Enum.sum()
    }

    context = context(champion, opponent, names)
    %{analysis | tips: tips(analysis, context)}
  end

  defp filter(lane_games, champion, opponent) do
    Enum.filter(lane_games, fn game ->
      (is_nil(champion) or game.champion_name == champion) and
        (is_nil(opponent) or game.opponent_champion_name == opponent)
    end)
  end

  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value

  defp curve(games, key) do
    for m <- @lane_minutes do
      values =
        games
        |> Enum.map(fn game ->
          game.minutes |> Enum.find(&(&1.minute == m)) |> minute_value(key)
        end)
        |> Enum.filter(&is_number/1)

      %{minute: m, avg: average(values), games: length(values)}
    end
  end

  defp minute_value(nil, _key), do: nil
  defp minute_value(minute, key), do: Map.get(minute, key)

  defp average([]), do: nil
  defp average(values), do: Float.round(Enum.sum(values) / length(values), 1)

  defp percent(_part, 0), do: nil
  defp percent(part, total), do: Float.round(part * 100 / total, 1)

  defp deaths_by_minute(deaths) do
    counts = Enum.frequencies_by(deaths, &div(&1.at_ms, 60_000))
    for m <- 0..14, do: %{minute: m, deaths: Map.get(counts, m, 0)}
  end

  # --- Tipps ------------------------------------------------------------------

  defp context(champion, opponent, names) do
    cond do
      opponent -> " gegen " <> ChampionsCore.display_name(names, opponent)
      champion -> " mit " <> ChampionsCore.display_name(names, champion)
      true -> ""
    end
  end

  defp tips(%Analysis{games: games}, _context) when games < @min_games, do: []

  defp tips(analysis, context) do
    [
      death_window_tip(analysis, context),
      gold_tip(analysis, context),
      cs_tip(analysis, context),
      gank_tip(analysis, context),
      many_deaths_tip(analysis, context)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp death_window_tip(%Analysis{deaths_total: total}, _context) when total < @min_deaths,
    do: nil

  defp death_window_tip(analysis, context) do
    {from, count} =
      0..(15 - @window_minutes)
      |> Enum.map(fn from ->
        count =
          analysis.deaths_by_minute
          |> Enum.filter(&(&1.minute >= from and &1.minute < from + @window_minutes))
          |> Enum.map(& &1.deaths)
          |> Enum.sum()

        {from, count}
      end)
      |> Enum.max_by(&elem(&1, 1))

    if count >= @window_min_deaths and count * 100 >= @window_min_share * analysis.deaths_total do
      %{
        kind: :death_window,
        text:
          "Du stirbst#{context} oft zwischen Minute #{from} und #{from + @window_minutes} " <>
            "(#{count} von #{analysis.deaths_total} Toden vor 15:00) – " <>
            "spiel in diesem Zeitfenster vorsichtiger."
      }
    end
  end

  defp gold_tip(analysis, context) do
    reliable = reliable_points(analysis.curves.gold)

    case behind_from(reliable) do
      %{minute: minute} ->
        last = List.last(reliable)

        %{
          kind: :gold_behind,
          text:
            "Ab Minute #{minute} fällst du#{context} im Gold zurück " <>
              "(Ø #{signed(last.avg)} Gold bei Minute #{last.minute}) – " <>
              "sichere zuerst deine Farm und vermeide schlechte Trades."
        }

      nil ->
        case List.last(reliable) do
          %{avg: avg, minute: minute} when avg >= @gold_ahead ->
            %{
              kind: :gold_ahead,
              text:
                "Du gewinnst die Lane#{context}: Ø #{signed(avg)} Gold bei Minute #{minute} – " <>
                  "nutze den Vorsprung für Plates, Roams und Drachen."
            }

          _ ->
            nil
        end
    end
  end

  defp reliable_points(curve), do: Enum.filter(curve, &(&1.games >= @min_games and &1.avg))

  # Frühester verlässlicher Punkt, ab dem ALLE folgenden ≤ @gold_behind liegen.
  defp behind_from(points) do
    points
    |> Enum.reverse()
    |> Enum.take_while(&(&1.avg <= @gold_behind))
    |> List.last()
  end

  defp cs_tip(analysis, context) do
    case Enum.find(reliable_points(analysis.curves.cs), &(&1.minute == 10)) do
      %{avg: avg} when avg <= @cs_behind_at_10 ->
        %{
          kind: :cs_behind,
          text:
            "Bei Minute 10 liegst du#{context} Ø #{format_number(-avg)} CS zurück – " <>
              "achte auf Last Hits, notfalls unter dem Turm."
        }

      _ ->
        nil
    end
  end

  defp gank_tip(%Analysis{deaths_total: total}, _context) when total < @min_deaths, do: nil

  defp gank_tip(analysis, context) do
    if analysis.gank_share >= @gank_min_share do
      %{
        kind: :ganks,
        text:
          "#{format_number(analysis.gank_share)} % deiner Tode vor 15:00#{context} sind Ganks " <>
            "(≥ 2 Gegner beteiligt) – ward den Fluss und behalte den gegnerischen Jungler im Blick."
      }
    end
  end

  defp many_deaths_tip(analysis, context) do
    if analysis.avg_deaths >= @many_deaths do
      %{
        kind: :many_deaths,
        text:
          "Ø #{format_number(analysis.avg_deaths)} Tode vor 15:00 pro Spiel#{context} – " <>
            "spiel die frühe Lane sicherer."
      }
    end
  end

  defp signed(value) when value >= 0, do: "+" <> format_number(value)
  defp signed(value), do: "-" <> format_number(-value)

  # Ganze Zahlen ohne, sonst eine Nachkommastelle mit deutschem Komma.
  defp format_number(value) do
    rounded = Float.round(value / 1, 1)

    if rounded == trunc(rounded) do
      Integer.to_string(trunc(rounded))
    else
      rounded |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")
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
