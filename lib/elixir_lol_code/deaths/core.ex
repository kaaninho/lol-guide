defmodule ElixirLolCode.Deaths.Core do
  @moduledoc """
  Functional Core der Todes-Analyse. Nur reine Funktionen.

  ## Ableitung (`derive/2`)

  `PlayerGame` + Roh-Timeline (match-v5) → `GameDeaths`: jedes `CHAMPION_KILL`-Event mit
  dem Spieler als Opfer wird zu einem `Death` mit Zeitpunkt, Position, eigener Seite,
  beteiligten Gegnern (Killer + Assists), Mitspielern im Umkreis von 2000 Einheiten
  (Positionen aus dem zeitlich nächsten Participant-Frame, höchstens 30 s entfernt) und
  „Trade“ (eigener Kill/Assist höchstens 15 s vor dem Tod).

  ## Einteilung (`classify/1`)

  - Phase nach Spielminute (abgerundet): früh < 14, Mitte 14–25, spät > 25.
  - Kartenbereich aus x/y (Riot-Koordinaten, blau unten links, rot oben rechts). Tode des
    roten Teams werden an der Fluss-Diagonale gespiegelt (`x' = 14800 − y`, `y' = 14800 − x`),
    danach gilt für beide Seiten: eigene Ecke unten links. Reihenfolge der Regeln:
    1. Basis: höchstens 5000 Einheiten von der eigenen bzw. gegnerischen Ecke
    2. Top-Lane: linker bzw. oberer Rand (2200 Einheiten breit), Bot-Lane: unterer bzw. rechter Rand
    3. Mid-Lane: Diagonale `|x − y| < 1400`
    4. Fluss: Gegen-Diagonale `|x + y − 14800| < 1300`
    5. sonst Dschungel
    Lanes und Dschungel zählen als „eigene“ Seite, wenn `x + y < 14800` (diesseits des Flusses).
  - Situation: „alleine“ ohne Mitspieler im Umkreis, sonst „mit Mitspielern“ (Teamkampf);
    ohne Frame-Daten „unbekannt“.

  ## Auswertung (`analyze/3`)

  Verteilungen, Raster-Heatmap (10 × 10, Sicht der blauen Seite) und bis zu 3 Muster-Sätze –
  Muster erst ab 10 Toden (`min_deaths`):

  - Brennpunkt: häufigste Kombination aus Phase und Bereich (≥ 3 Tode, ≥ 15 %), mit Zusatz
    „meist ohne Mitspieler“ bzw. „meist im Teamkampf“ ab 60 % dieser Tode.
  - Alleine: ≥ 50 % der Tode (mit bekannter Situation) ohne Mitspieler in der Nähe.
  - Überzahl: ≥ 30 % der Tode gegen 3 oder mehr Gegner.
  - Kein Trade: ≥ 70 % der Tode ohne eigenen Kill/Assist kurz davor.
  - Gegnerischer Dschungel: ≥ 20 % der Tode dort.
  """

  alias ElixirLolCode.Deaths.{Analysis, Death, GameDeaths}
  alias ElixirLolCode.Matches.PlayerGame

  @map_max 14_800
  @base_radius 5_000
  @lane_edge 2_200
  @mid_band 1_400
  @river_band 1_300

  @nearby_radius 2_000
  @frame_tolerance_ms 30_000
  @trade_window_ms 15_000

  @early_until 14
  @mid_until 25

  @grid_size 10
  @min_deaths 10

  @hotspot_min_count 3
  @hotspot_min_share 15
  @mostly_share 60
  @alone_share 50
  @outnumbered 3
  @outnumbered_share 30
  @no_trade_share 70
  @enemy_jungle_share 20
  @max_patterns 3

  @phases [
    early: {"Früh (bis Min. 13)", "vor Min. 14"},
    mid: {"Mitte (Min. 14–25)", "zwischen Min. 14 und 25"},
    late: {"Spät (ab Min. 26)", "nach Min. 25"}
  ]

  @areas [
    own_base: {"Eigene Basis", "in der eigenen Basis"},
    own_top: {"Top-Lane, eigene Seite", "auf der Top-Lane (eigene Seite)"},
    own_mid: {"Mid-Lane, eigene Seite", "auf der Mid-Lane (eigene Seite)"},
    own_bot: {"Bot-Lane, eigene Seite", "auf der Bot-Lane (eigene Seite)"},
    own_jungle: {"Eigener Dschungel", "im eigenen Dschungel"},
    river: {"Fluss", "im Fluss"},
    enemy_jungle: {"Gegnerischer Dschungel", "im gegnerischen Dschungel"},
    enemy_top: {"Top-Lane, gegnerische Seite", "auf der Top-Lane (gegnerische Seite)"},
    enemy_mid: {"Mid-Lane, gegnerische Seite", "auf der Mid-Lane (gegnerische Seite)"},
    enemy_bot: {"Bot-Lane, gegnerische Seite", "auf der Bot-Lane (gegnerische Seite)"},
    enemy_base: {"Gegnerische Basis", "in der gegnerischen Basis"},
    unknown: {"Ohne Position", "ohne bekannte Position"}
  ]

  @situations [
    alone: "Alleine",
    team: "Mit Mitspielern (Teamkampf)",
    unknown: "Unbekannt"
  ]

  @trades [traded: "Mit Kill/Assist kurz davor", no_trade: "Ohne Trade"]

  @type phase :: :early | :mid | :late
  @type area ::
          :own_base
          | :own_top
          | :own_mid
          | :own_bot
          | :own_jungle
          | :river
          | :enemy_jungle
          | :enemy_top
          | :enemy_mid
          | :enemy_bot
          | :enemy_base
          | :unknown
  @type situation :: :alone | :team | :unknown
  @type skip_reason :: :remake | :no_timeline | :invalid_timeline

  @type classified :: %{
          match_id: String.t(),
          at_ms: non_neg_integer(),
          minute: non_neg_integer(),
          phase: phase(),
          area: area(),
          situation: situation(),
          traded: boolean(),
          enemies: non_neg_integer(),
          allies_nearby: non_neg_integer() | nil,
          killer_champion: String.t() | nil,
          x: integer() | nil,
          y: integer() | nil,
          nx: integer() | nil,
          ny: integer() | nil
        }

  @doc "Mindestanzahl Tode für Muster-Sätze."
  @spec min_deaths() :: pos_integer()
  def min_deaths, do: @min_deaths

  @doc "Kartengröße (Riot-Koordinaten) für Darstellungen."
  @spec map_max() :: pos_integer()
  def map_max, do: @map_max

  # ---------------------------------------------------------------------------
  # Ableitung
  # ---------------------------------------------------------------------------

  @doc "Braucht das Spiel eine Timeline? `false` für Remakes."
  @spec derivable?(PlayerGame.t()) :: boolean()
  def derivable?(%PlayerGame{remake: true}), do: false
  def derivable?(%PlayerGame{}), do: true

  @doc "Eigene Tode eines Spiels aus der Roh-Timeline; Remakes/ohne Timeline mit Grund übersprungen."
  @spec derive(PlayerGame.t(), map() | nil) :: {:ok, GameDeaths.t()} | {:skip, skip_reason()}
  def derive(%PlayerGame{remake: true}, _raw_timeline), do: {:skip, :remake}
  def derive(%PlayerGame{}, raw_timeline) when not is_map(raw_timeline), do: {:skip, :no_timeline}

  def derive(%PlayerGame{} = game, raw_timeline) do
    info = get(raw_timeline, "info", %{})
    ids = participant_ids(raw_timeline, info)
    my_id = Map.get(ids, game.puuid)

    with frames when is_list(frames) <- get(info, "frames", nil),
         true <- is_integer(my_id) do
      frames = valid_frames(frames)
      ally_ids = ally_ids(game, ids, my_id)
      champions = champions_by_id(game, ids)
      events = champion_kills(frames)

      takedowns =
        for e <- events,
            e["killerId"] == my_id or my_id in List.wrap(e["assistingParticipantIds"]),
            do: e["timestamp"]

      deaths =
        for e <- events, e["victimId"] == my_id do
          death(e, game, my_id, ally_ids, champions, frames, takedowns)
        end

      {:ok, %GameDeaths{match_id: game.match_id, puuid: game.puuid, deaths: deaths}}
    else
      _ -> {:skip, :invalid_timeline}
    end
  end

  defp death(event, game, my_id, ally_ids, champions, frames, takedowns) do
    at = event["timestamp"]
    killer = get(event, "killerId", 0)
    assists = event |> get("assistingParticipantIds", []) |> List.wrap()
    {x, y} = position(get(event, "position", nil))

    %Death{
      match_id: game.match_id,
      at_ms: at,
      x: x,
      y: y,
      team_id: team_id(game, my_id),
      killer_champion: if(is_integer(killer) and killer > 0, do: Map.get(champions, killer)),
      enemies: if(is_integer(killer) and killer > 0, do: 1, else: 0) + length(assists),
      allies_nearby: allies_nearby(frames, at, {x, y}, ally_ids),
      traded: Enum.any?(takedowns, &(&1 <= at and &1 >= at - @trade_window_ms))
    }
  end

  defp team_id(%PlayerGame{team_id: team}, _my_id) when team in [100, 200], do: team
  defp team_id(_game, my_id) when my_id <= 5, do: 100
  defp team_id(_game, _my_id), do: 200

  # Mitspieler-IDs: aus den gespeicherten Mitspielern, sonst über die übliche Verteilung 1–5/6–10.
  defp ally_ids(game, ids, my_id) do
    from_game =
      game.allies
      |> Enum.map(&Map.get(ids, &1.puuid))
      |> Enum.filter(&is_integer/1)

    if from_game != [] do
      from_game
    else
      range = if my_id <= 5, do: 1..5, else: 6..10
      Enum.reject(range, &(&1 == my_id))
    end
  end

  defp allies_nearby(_frames, _at, {nil, _}, _ally_ids), do: nil

  defp allies_nearby(frames, at, {x, y}, ally_ids) do
    frame =
      frames
      |> Enum.filter(&(abs(&1["timestamp"] - at) <= @frame_tolerance_ms))
      |> Enum.min_by(&abs(&1["timestamp"] - at), fn -> nil end)

    positions =
      if frame do
        pfs = get(frame, "participantFrames", %{})

        ally_ids
        |> Enum.map(&position(get(Map.get(pfs, Integer.to_string(&1), %{}), "position", nil)))
        |> Enum.filter(fn {ax, _ay} -> is_integer(ax) end)
      else
        []
      end

    case positions do
      [] -> nil
      _ -> Enum.count(positions, fn {ax, ay} -> distance({x, y}, {ax, ay}) <= @nearby_radius end)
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

  defp champion_kills(frames) do
    frames
    |> Enum.flat_map(&List.wrap(get(&1, "events", [])))
    |> Enum.filter(
      &match?(%{"type" => "CHAMPION_KILL", "timestamp" => ts} when is_integer(ts), &1)
    )
    |> Enum.sort_by(& &1["timestamp"])
  end

  defp position(%{"x" => x, "y" => y}) when is_number(x) and is_number(y),
    do: {trunc(x), trunc(y)}

  defp position(_), do: {nil, nil}

  defp distance({x1, y1}, {x2, y2}), do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2)

  # ---------------------------------------------------------------------------
  # Einteilung
  # ---------------------------------------------------------------------------

  @doc "Phase zur Spielminute (abgerundet): früh < 14, Mitte 14–25, spät > 25."
  @spec phase(non_neg_integer()) :: phase()
  def phase(minute) when minute < @early_until, do: :early
  def phase(minute) when minute <= @mid_until, do: :mid
  def phase(_minute), do: :late

  @doc """
  Position aus Sicht der blauen Seite: Tode des roten Teams (200) werden an der
  Fluss-Diagonale gespiegelt, sodass die eigene Basis immer unten links liegt.
  """
  @spec normalize(integer() | nil, integer() | nil, integer() | nil) ::
          {integer() | nil, integer() | nil}
  def normalize(x, y, _team) when is_nil(x) or is_nil(y), do: {nil, nil}
  def normalize(x, y, 200), do: {@map_max - y, @map_max - x}
  def normalize(x, y, _team), do: {x, y}

  @doc "Kartenbereich eines Todes aus Rohposition und eigener Seite (siehe Moduldoku)."
  @spec area(integer() | nil, integer() | nil, integer() | nil) :: area()
  def area(x, y, team) do
    case normalize(x, y, team) do
      {nil, _} -> :unknown
      {nx, ny} -> blue_area(nx, ny)
    end
  end

  defp blue_area(x, y) do
    own_half = x + y < @map_max

    cond do
      distance({x, y}, {0, 0}) <= @base_radius -> :own_base
      distance({x, y}, {@map_max, @map_max}) <= @base_radius -> :enemy_base
      x < @lane_edge or y > @map_max - @lane_edge -> side(own_half, :own_top, :enemy_top)
      y < @lane_edge or x > @map_max - @lane_edge -> side(own_half, :own_bot, :enemy_bot)
      abs(x - y) < @mid_band -> side(own_half, :own_mid, :enemy_mid)
      abs(x + y - @map_max) < @river_band -> :river
      true -> side(own_half, :own_jungle, :enemy_jungle)
    end
  end

  defp side(true, own, _enemy), do: own
  defp side(false, _own, enemy), do: enemy

  @doc "Situation: `:alone` ohne Mitspieler im Umkreis, `:team` mit, `:unknown` ohne Daten."
  @spec situation(non_neg_integer() | nil) :: situation()
  def situation(nil), do: :unknown
  def situation(0), do: :alone
  def situation(n) when is_integer(n), do: :team

  @doc "Ein Tod mit Minute, Phase, Bereich, Situation und gespiegelter Position (`nx`, `ny`)."
  @spec classify(Death.t()) :: classified()
  def classify(%Death{} = death) do
    minute = div(death.at_ms, 60_000)
    {nx, ny} = normalize(death.x, death.y, death.team_id)

    %{
      match_id: death.match_id,
      at_ms: death.at_ms,
      minute: minute,
      phase: phase(minute),
      area: area(death.x, death.y, death.team_id),
      situation: situation(death.allies_nearby),
      traded: death.traded,
      enemies: death.enemies,
      allies_nearby: death.allies_nearby,
      killer_champion: death.killer_champion,
      x: death.x,
      y: death.y,
      nx: nx,
      ny: ny
    }
  end

  @doc "Anzeigename eines Bereichs."
  @spec area_label(area()) :: String.t()
  def area_label(area), do: @areas |> Keyword.fetch!(area) |> elem(0)

  @doc "Anzeigename einer Phase."
  @spec phase_label(phase()) :: String.t()
  def phase_label(phase), do: @phases |> Keyword.fetch!(phase) |> elem(0)

  @doc "Anzeigename einer Situation."
  @spec situation_label(situation()) :: String.t()
  def situation_label(situation), do: Keyword.fetch!(@situations, situation)

  # ---------------------------------------------------------------------------
  # Auswertung
  # ---------------------------------------------------------------------------

  @doc """
  Wertet die Tode einer Auswahl von Spielen aus. `games`: die (bereits gefilterten)
  `PlayerGame`s, Remakes zählen nicht; `game_deaths`: `GameDeaths` je Match-ID (Spiele ohne
  Eintrag gelten als „ohne Timeline“). Option `min_deaths` (Default #{@min_deaths}).
  """
  @spec analyze([PlayerGame.t()], %{optional(String.t()) => GameDeaths.t()}, keyword()) ::
          Analysis.t()
  def analyze(games, game_deaths, opts \\ []) do
    min_deaths = Keyword.get(opts, :min_deaths, @min_deaths)
    games = Enum.reject(games, & &1.remake)
    {with_timeline, without} = Enum.split_with(games, &Map.has_key?(game_deaths, &1.match_id))

    deaths =
      with_timeline
      |> Enum.flat_map(&Map.fetch!(game_deaths, &1.match_id).deaths)
      |> Enum.map(&classify/1)

    total = length(deaths)
    games_count = length(with_timeline)

    by_phase = buckets(deaths, & &1.phase, @phases, total, keep_empty: true)
    by_area = deaths |> buckets(& &1.area, @areas, total) |> Enum.sort_by(&(-&1.count))
    by_situation = buckets(deaths, & &1.situation, @situations, total)

    by_trade =
      buckets(deaths, &if(&1.traded, do: :traded, else: :no_trade), label_pairs(@trades), total)

    patterns = if total >= min_deaths, do: patterns(deaths, total), else: []
    avg = if games_count > 0, do: Float.round(total / games_count, 1)

    %Analysis{
      games: games_count,
      games_without_timeline: length(without),
      deaths_total: total,
      avg_per_game: avg,
      by_phase: by_phase,
      by_area: by_area,
      by_situation: by_situation,
      by_trade: by_trade,
      grid: grid(deaths),
      grid_size: @grid_size,
      points: Enum.filter(deaths, &is_integer(&1.nx)),
      patterns: patterns,
      summary: summary(total, avg, patterns, min_deaths)
    }
  end

  @doc "Klassifizierte Tode eines einzelnen Spiels, nach Zeit (für die Spielauswertung)."
  @spec game_view(GameDeaths.t()) :: [classified()]
  def game_view(%GameDeaths{deaths: deaths}),
    do: deaths |> Enum.sort_by(& &1.at_ms) |> Enum.map(&classify/1)

  defp label_pairs(pairs), do: Enum.map(pairs, fn {key, label} -> {key, {label, label}} end)

  defp buckets(deaths, key_fun, defs, total, opts \\ []) do
    defs =
      Enum.map(defs, fn
        {key, {label, _}} -> {key, label}
        {key, label} -> {key, label}
      end)

    counts = Enum.frequencies_by(deaths, key_fun)

    defs
    |> Enum.map(fn {key, label} ->
      count = Map.get(counts, key, 0)
      %{key: key, label: label, count: count, share: share(count, total)}
    end)
    |> then(fn rows ->
      if opts[:keep_empty], do: rows, else: Enum.filter(rows, &(&1.count > 0))
    end)
  end

  defp share(_count, 0), do: 0.0
  defp share(count, total), do: Float.round(count * 100 / total, 1)

  defp grid(deaths) do
    cell = @map_max / @grid_size

    deaths
    |> Enum.filter(&is_integer(&1.nx))
    |> Enum.frequencies_by(&{cell_index(&1.nx, cell), cell_index(&1.ny, cell)})
    |> Enum.map(fn {{col, row}, count} -> %{col: col, row: row, count: count} end)
    |> Enum.sort_by(&{&1.row, &1.col})
  end

  defp cell_index(value, cell),
    do: value |> Kernel./(cell) |> floor() |> max(0) |> min(@grid_size - 1)

  # -- Muster -----------------------------------------------------------------

  defp patterns(deaths, total) do
    hotspot = hotspot(deaths, total)

    others =
      [
        alone(deaths),
        outnumbered(deaths, total),
        no_trade(deaths, total),
        enemy_jungle(deaths, total)
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.sort_by(fn {share, _text} -> -share end)
      |> Enum.map(&elem(&1, 1))

    ([hotspot] ++ others)
    |> Enum.reject(&is_nil/1)
    |> Enum.take(@max_patterns)
  end

  defp hotspot(deaths, total) do
    groups =
      deaths
      |> Enum.reject(&(&1.area == :unknown))
      |> Enum.group_by(&{&1.phase, &1.area})

    if groups == %{} do
      nil
    else
      {{phase, area}, group} =
        Enum.max_by(groups, fn {{phase, area}, group} ->
          {length(group), -phase_index(phase), -area_index(area)}
        end)

      count = length(group)
      pct = share(count, total)

      if count >= @hotspot_min_count and pct >= @hotspot_min_share do
        "#{percent(pct)} deiner Tode #{phrase(@phases, phase)} #{phrase(@areas, area)}" <>
          mostly(group) <> "."
      end
    end
  end

  defp mostly(group) do
    known = Enum.reject(group, &(&1.situation == :unknown))
    n = length(known)
    alone = Enum.count(known, &(&1.situation == :alone))

    cond do
      n == 0 -> ""
      alone * 100 / n >= @mostly_share -> ", meist ohne Mitspieler in der Nähe"
      (n - alone) * 100 / n >= @mostly_share -> ", meist im Teamkampf"
      true -> ""
    end
  end

  defp alone(deaths) do
    known = Enum.reject(deaths, &(&1.situation == :unknown))
    pct = share(Enum.count(known, &(&1.situation == :alone)), length(known))

    if known != [] and pct >= @alone_share,
      do: {pct, "#{percent(pct)} deiner Tode ohne Mitspieler in der Nähe."}
  end

  defp outnumbered(deaths, total) do
    pct = share(Enum.count(deaths, &(&1.enemies >= @outnumbered)), total)

    if pct >= @outnumbered_share,
      do: {pct, "#{percent(pct)} deiner Tode gegen #{@outnumbered} oder mehr Gegner."}
  end

  defp no_trade(deaths, total) do
    pct = share(Enum.count(deaths, &(not &1.traded)), total)

    if pct >= @no_trade_share,
      do:
        {pct,
         "#{percent(pct)} deiner Tode ohne eigenen Kill oder Assist kurz davor (kein Trade)."}
  end

  defp enemy_jungle(deaths, total) do
    pct = share(Enum.count(deaths, &(&1.area == :enemy_jungle)), total)

    if pct >= @enemy_jungle_share,
      do: {pct, "#{percent(pct)} deiner Tode im gegnerischen Dschungel."}
  end

  # Kurzfazit als Teilaussagen mit eigenem Ton: Muster negativ, „kein Muster“ positiv,
  # die Durchschnittszahl neutral.
  defp summary(total, _avg, _patterns, min_deaths) when total < min_deaths do
    [
      %{
        tone: :neutral,
        text: "Zu wenige Tode für Muster (mindestens #{min_deaths} aus Spielen mit Timeline)."
      }
    ]
  end

  defp summary(_total, avg, [first | _], _min) do
    [
      %{tone: :negative, text: String.trim_trailing(first, ".")},
      %{tone: :neutral, text: "Ø #{decimal(avg)} Tode pro Spiel"}
    ]
  end

  defp summary(_total, avg, [], _min) do
    [
      %{tone: :positive, text: "Kein auffälliges Muster"},
      %{tone: :neutral, text: "Ø #{decimal(avg)} Tode pro Spiel"}
    ]
  end

  defp phrase(defs, key), do: defs |> Keyword.fetch!(key) |> elem(1)

  defp phase_index(phase), do: Enum.find_index(@phases, &(elem(&1, 0) == phase))
  defp area_index(area), do: Enum.find_index(@areas, &(elem(&1, 0) == area))

  defp percent(value), do: "#{round(value)} %"

  defp decimal(nil), do: "–"

  defp decimal(value),
    do: value |> Kernel./(1) |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")

  defp get(map, key, default) when is_map(map), do: Map.get(map, key, default)
  defp get(_other, _key, default), do: default
end
