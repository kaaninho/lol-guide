defmodule ElixirLolCode.Insights.Core do
  @moduledoc """
  Functional Core für Erkenntnisse aus der eigenen Historie. Nur reine Funktionen.

  Eingabe ist immer eine Liste von `PlayerGame`s EINES Spielers (aus seiner Sicht).
  Remakes werden überall ignoriert. Ausgabe sind `Insights.Row`s (siehe deren Doku).

  VERTRAG (Signaturen, Keys und Sortierung nicht ändern). Implementierung: Insights-Core-Agent.

  Gemeinsame Optionen (`opts`):
  - `min_games` (Default 3): darunter `low_sample: true`
  - `utc_offset_minutes` (Default 0): für Stunde/Wochentag/Sessions
  - `session_gap_minutes` (Default 30): Pause, ab der eine neue Session beginnt
  - `champion_names` (Default `%{}`): `%{id => Anzeigename}` für Labels (Keys bleiben IDs);
    fehlt ein Name, wird die ID lesbar gemacht ("AurelionSol" → "Aurelion Sol")

  Sortierung, wenn nicht anders angegeben: `confidence` absteigend, dann `games` absteigend
  (danach `key`, damit das Ergebnis deterministisch ist).

  Konventionen der Implementierung:
  - Es werden nur Zeilen (Buckets) mit mindestens einem Spiel ausgegeben; leere Eingabe → `[]`.
  - Raten in `metrics` (`kill_participation`, `damage_share`, `first_blood_rate`, …) sind
    immer Prozent (0..100, 1 Nachkommastelle).
  - `kda` = (Σ Kills + Σ Assists) / max(Σ Deaths, 1), 2 Nachkommastellen.
  - Pro-Minute-Werte = Summe / Σ Spielminuten (nil bei 0 Minuten).
  - `nil`-Felder zählen bei Summen als 0 und bei Durchschnitten als "keine Daten".
  - Spiele ohne `started_at` fehlen in hours/weekdays/tilt/sessions, ohne `duration_seconds`
    in game_length, ohne `patch` in trend.
  """

  alias ElixirLolCode.Champions.Core, as: ChampionsCore
  alias ElixirLolCode.Insights.{Report, Row}
  alias ElixirLolCode.Matches.PlayerGame

  @type games :: [PlayerGame.t()]

  @weekday_labels %{
    1 => "Montag",
    2 => "Dienstag",
    3 => "Mittwoch",
    4 => "Donnerstag",
    5 => "Freitag",
    6 => "Samstag",
    7 => "Sonntag"
  }

  @game_length_labels %{early: "Unter 25 Min.", mid: "25–35 Min.", late: "Über 35 Min."}

  @timeline_fields [
    :gold_diff_at_10,
    :gold_diff_at_15,
    :cs_diff_at_10,
    :cs_diff_at_15,
    :xp_diff_at_10,
    :xp_diff_at_15,
    :deaths_before_15
  ]

  # ---------------------------------------------------------------------------
  # Statistik
  # ---------------------------------------------------------------------------

  @doc "Wilson-Score-Untergrenze (Anteil 0.0..1.0). 0 Spiele → 0.0."
  @spec wilson_lower_bound(non_neg_integer(), non_neg_integer(), float()) :: float()
  def wilson_lower_bound(wins, games, z \\ 1.96)
  def wilson_lower_bound(wins, games, _z) when games <= 0 or wins <= 0, do: 0.0

  def wilson_lower_bound(wins, games, z) do
    n = games / 1
    p = wins / n
    z2 = z * z
    center = p + z2 / (2 * n)
    margin = z * :math.sqrt(p * (1 - p) / n + z2 / (4 * n * n))

    ((center - margin) / (1 + z2 / n)) |> max(0.0) |> min(1.0)
  end

  # ---------------------------------------------------------------------------
  # Report
  # ---------------------------------------------------------------------------

  @doc "Alle Auswertungen auf einmal."
  @spec report(games(), keyword()) :: Report.t()
  def report(games, opts \\ []) do
    played = playable(games)
    wins = Enum.count(played, &won?/1)

    %Report{
      games: length(played),
      wins: wins,
      losses: length(played) - wins,
      win_rate: percent(wins, length(played)) || 0.0,
      champion_pool: champion_pool(played, opts),
      matchups: matchups(played, opts),
      synergies: synergies(played, opts),
      duo_partners: duo_partners(played, opts),
      game_length: game_length(played, opts),
      hours: hours(played, opts),
      weekdays: weekdays(played, opts),
      tilt: tilt(played, opts),
      sessions: sessions(played, opts),
      lane_phase: lane_phase(played, opts),
      objectives: objectives(played, opts),
      trend: trend(played, opts)
    }
  end

  @doc """
  Lane-Gegner-Champions (ohne Remakes) nach Häufigkeit, bei Gleichstand alphabetisch – für die
  Champion-Suche („häufigste Gegner zuerst“).
  """
  @spec frequent_enemies(games()) :: [String.t()]
  def frequent_enemies(games) do
    games
    |> playable()
    |> Enum.map(& &1.opponent_champion_name)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.frequencies()
    |> Enum.sort_by(fn {id, n} -> {-n, id} end)
    |> Enum.map(&elem(&1, 0))
  end

  @doc "Alle Lane-Gegner-Champions (ohne Remakes), eindeutig und alphabetisch – für Auswahllisten."
  @spec enemy_champions(games()) :: [String.t()]
  def enemy_champions(games) do
    games
    |> playable()
    |> Enum.map(& &1.opponent_champion_name)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # ---------------------------------------------------------------------------
  # Champions & Matchups
  # ---------------------------------------------------------------------------

  @doc """
  key: champion_name. metrics: kda, avg_kills, avg_deaths, avg_assists, cs_per_min,
  kill_participation, damage_share, vision_per_min.
  """
  @spec champion_pool(games(), keyword()) :: [Row.t()]
  def champion_pool(games, opts \\ []) do
    games
    |> playable()
    |> Enum.group_by(& &1.champion_name)
    |> Enum.map(fn {champ, group} ->
      build_row(champ, label(champ, opts), group, opts, %{
        kda: kda(group),
        avg_kills: avg(group, & &1.kills),
        avg_deaths: avg(group, & &1.deaths),
        avg_assists: avg(group, & &1.assists),
        cs_per_min: per_min(group, & &1.cs),
        kill_participation: avg_percent(group, & &1.kill_participation),
        damage_share: avg_percent(group, & &1.damage_share),
        vision_per_min: per_min(group, & &1.vision_score)
      })
    end)
    |> sort_default()
  end

  @doc """
  key: {my_champion, opponent_champion} (nur Spiele mit Lane-Gegner).
  metrics: kda, avg_gold_diff_at_15, avg_cs_diff_at_15 (nil wenn keine Timeline-Daten).
  """
  @spec matchups(games(), keyword()) :: [Row.t()]
  def matchups(games, opts \\ []) do
    games
    |> playable()
    |> Enum.filter(&(&1.opponent_champion_name != nil))
    |> Enum.group_by(&{&1.champion_name, &1.opponent_champion_name})
    |> Enum.map(fn {{mine, theirs} = key, group} ->
      build_row(key, "#{label(mine, opts)} vs. #{label(theirs, opts)}", group, opts, %{
        kda: kda(group),
        avg_gold_diff_at_15: avg(group, & &1.gold_diff_at_15),
        avg_cs_diff_at_15: avg(group, & &1.cs_diff_at_15)
      })
    end)
    |> sort_default()
  end

  @doc """
  Pick-Helfer: Gegner-Lane-Champion bekannt → welche eigenen Champions?
  Nur Champions mit Spielen gegen genau diesen Gegner; key: my_champion.
  Option `team_position` filtert auf eine Rolle.
  metrics: avg_gold_diff_at_15, overall_win_rate (Winrate des Champs insgesamt).

  Mit `team_position` bezieht sich auch `overall_win_rate` nur auf Spiele in dieser Rolle.
  """
  @spec pick_suggestions(games(), enemy_champion :: String.t(), keyword()) :: [Row.t()]
  def pick_suggestions(games, enemy_champion, opts \\ []) do
    pool =
      case Keyword.get(opts, :team_position) do
        nil -> playable(games)
        position -> games |> playable() |> Enum.filter(&(&1.team_position == position))
      end

    by_champion = Enum.group_by(pool, & &1.champion_name)

    pool
    |> Enum.filter(&(&1.opponent_champion_name == enemy_champion))
    |> Enum.group_by(& &1.champion_name)
    |> Enum.map(fn {champ, group} ->
      build_row(champ, label(champ, opts), group, opts, %{
        avg_gold_diff_at_15: avg(group, & &1.gold_diff_at_15),
        overall_win_rate: win_rate(Map.fetch!(by_champion, champ))
      })
    end)
    |> sort_default()
  end

  # ---------------------------------------------------------------------------
  # Mitspieler
  # ---------------------------------------------------------------------------

  @doc "key: Champion-Name eines Mitspielers. metrics: %{}."
  @spec synergies(games(), keyword()) :: [Row.t()]
  def synergies(games, opts \\ []) do
    games
    |> playable()
    |> Enum.flat_map(fn game ->
      game
      |> allies()
      |> Enum.map(&Map.get(&1, :champion_name))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.map(&{&1, game})
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {champ, group} -> build_row(champ, label(champ, opts), group, opts, %{}) end)
    |> sort_default()
  end

  @doc """
  Mitspieler, mit denen man mind. 2 Spiele zusammen hatte (wahrscheinlich Duo).
  key: puuid, label: game_name (oder "Unbekannt"). Sortierung: games absteigend.

  Label ist der jüngste bekannte game_name; Gleichstand bei games → confidence, dann puuid.
  """
  @spec duo_partners(games(), keyword()) :: [Row.t()]
  def duo_partners(games, opts \\ []) do
    games
    |> playable()
    |> sort_chronologically()
    |> Enum.flat_map(fn game ->
      game
      |> allies()
      |> Enum.reject(&is_nil(Map.get(&1, :puuid)))
      |> Enum.uniq_by(& &1.puuid)
      |> Enum.map(&{&1, game})
    end)
    |> Enum.group_by(fn {ally, _game} -> ally.puuid end)
    |> Enum.filter(fn {_puuid, entries} -> length(entries) >= 2 end)
    |> Enum.map(fn {puuid, entries} ->
      name =
        entries
        |> Enum.map(fn {ally, _game} -> Map.get(ally, :game_name) end)
        |> Enum.reject(&(&1 in [nil, ""]))
        |> List.last()

      build_row(puuid, name || "Unbekannt", Enum.map(entries, &elem(&1, 1)), opts, %{})
    end)
    |> Enum.sort_by(&{-&1.games, -&1.confidence, &1.key})
  end

  # ---------------------------------------------------------------------------
  # Zeit
  # ---------------------------------------------------------------------------

  @doc """
  key: :early (< 25 min), :mid (25–35 min), :late (> 35 min). Sortierung: early, mid, late.
  metrics: avg_minutes.

  Grenzen: genau 25:00 und genau 35:00 zählen zu :mid.
  """
  @spec game_length(games(), keyword()) :: [Row.t()]
  def game_length(games, opts \\ []) do
    grouped =
      games
      |> playable()
      |> Enum.filter(&is_integer(&1.duration_seconds))
      |> Enum.group_by(&length_bucket(&1.duration_seconds))

    for bucket <- [:early, :mid, :late], group = Map.get(grouped, bucket), group != nil do
      build_row(bucket, @game_length_labels[bucket], group, opts, %{
        avg_minutes: avg(group, fn game -> game.duration_seconds / 60 end)
      })
    end
  end

  defp length_bucket(seconds) when seconds < 25 * 60, do: :early
  defp length_bucket(seconds) when seconds <= 35 * 60, do: :mid
  defp length_bucket(_seconds), do: :late

  @doc "key: Stunde 0..23 (lokal per utc_offset_minutes, Spielstart). Sortierung: nach Stunde. Nur Stunden mit Spielen."
  @spec hours(games(), keyword()) :: [Row.t()]
  def hours(games, opts \\ []) do
    games
    |> local_starts(opts)
    |> Enum.group_by(fn {local, _game} -> local.hour end, &elem(&1, 1))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {hour, group} -> build_row(hour, "#{hour} Uhr", group, opts, %{}) end)
  end

  @doc "key: Wochentag 1..7 (Mo = 1). Sortierung: nach Tag. Nur Tage mit Spielen."
  @spec weekdays(games(), keyword()) :: [Row.t()]
  def weekdays(games, opts \\ []) do
    games
    |> local_starts(opts)
    |> Enum.group_by(fn {local, _game} -> Date.day_of_week(local) end, &elem(&1, 1))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {day, group} -> build_row(day, @weekday_labels[day], group, opts, %{}) end)
  end

  defp local_starts(games, opts) do
    offset = Keyword.get(opts, :utc_offset_minutes, 0)

    games
    |> playable()
    |> Enum.filter(&match?(%DateTime{}, &1.started_at))
    |> Enum.map(&{DateTime.add(&1.started_at, offset * 60, :second), &1})
  end

  # ---------------------------------------------------------------------------
  # Tilt & Sessions
  # ---------------------------------------------------------------------------

  @doc """
  Tilt: Winrate in Abhängigkeit von der Niederlagen-Serie DIREKT davor (innerhalb derselben Session).
  key: 0, 1, 2, 3 (3 = drei oder mehr). Sortierung nach key.
  """
  @spec tilt(games(), keyword()) :: [Row.t()]
  def tilt(games, opts \\ []) do
    games
    |> split_sessions(opts)
    |> Enum.flat_map(&loss_streaks/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {streak, group} ->
      label = if streak >= 3, do: "Nach 3+ Niederlagen", else: "Nach #{streak} Niederlagen"
      build_row(streak, label, group, opts, %{})
    end)
  end

  defp loss_streaks(session) do
    {pairs, _streak} =
      Enum.map_reduce(session, 0, fn game, streak ->
        next = if won?(game), do: 0, else: streak + 1
        {{min(streak, 3), game}, next}
      end)

    pairs
  end

  @doc """
  Winrate nach Position des Spiels in der Session. key: 1, 2, 3, 4, 5 (5 = fünftes oder später).
  Sortierung nach key. metrics: sessions (Anzahl Sessions insgesamt, in jeder Zeile gleich).
  """
  @spec sessions(games(), keyword()) :: [Row.t()]
  def sessions(games, opts \\ []) do
    sessions = split_sessions(games, opts)
    count = length(sessions)

    sessions
    |> Enum.flat_map(fn session ->
      session |> Enum.with_index(1) |> Enum.map(fn {game, pos} -> {min(pos, 5), game} end)
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {pos, group} ->
      label = if pos >= 5, do: "Spiel 5+", else: "Spiel #{pos}"
      build_row(pos, label, group, opts, %{sessions: count})
    end)
  end

  # Teilt die Spiele (mit started_at) chronologisch in Sessions. Eine neue Session beginnt,
  # wenn zwischen Ende des vorigen und Start des nächsten Spiels mehr als
  # `session_gap_minutes` liegen. Fehlt ended_at, gilt started_at + duration_seconds.
  defp split_sessions(games, opts) do
    gap_seconds = Keyword.get(opts, :session_gap_minutes, 30) * 60

    games
    |> playable()
    |> Enum.filter(&match?(%DateTime{}, &1.started_at))
    |> sort_chronologically()
    |> Enum.chunk_while(
      [],
      fn
        game, [] ->
          {:cont, [game]}

        game, [prev | _] = acc ->
          if DateTime.diff(game.started_at, end_of(prev), :second) > gap_seconds do
            {:cont, Enum.reverse(acc), [game]}
          else
            {:cont, [game | acc]}
          end
      end,
      fn
        [] -> {:cont, []}
        acc -> {:cont, Enum.reverse(acc), []}
      end
    )
  end

  defp end_of(%{ended_at: %DateTime{} = ended_at}), do: ended_at

  defp end_of(%{started_at: started_at, duration_seconds: duration}),
    do: DateTime.add(started_at, duration || 0, :second)

  # ---------------------------------------------------------------------------
  # Lane-Phase, Objectives, Trend
  # ---------------------------------------------------------------------------

  @doc """
  Lane-Phase pro eigenem Champion (nur Spiele mit Timeline-Daten). key: champion_name.
  metrics: avg_gold_diff_at_10, avg_gold_diff_at_15, avg_cs_diff_at_10, avg_cs_diff_at_15,
  avg_xp_diff_at_15, avg_deaths_before_15, lane_lead_rate (Anteil gold_diff_at_15 > 0, Prozent),
  win_rate_when_ahead, win_rate_when_behind (Prozent oder nil).

  "Mit Timeline-Daten" = mindestens ein Timeline-Feld ist gesetzt. Vorne/hinten bezieht sich
  auf gold_diff_at_15 > 0 bzw. < 0 (genau 0 zählt zu keinem von beiden).
  """
  @spec lane_phase(games(), keyword()) :: [Row.t()]
  def lane_phase(games, opts \\ []) do
    games
    |> playable()
    |> Enum.filter(fn game -> Enum.any?(@timeline_fields, &(Map.get(game, &1) != nil)) end)
    |> Enum.group_by(& &1.champion_name)
    |> Enum.map(fn {champ, group} ->
      with_gold15 = Enum.filter(group, &is_number(&1.gold_diff_at_15))
      ahead = Enum.filter(with_gold15, &(&1.gold_diff_at_15 > 0))
      behind = Enum.filter(with_gold15, &(&1.gold_diff_at_15 < 0))

      build_row(champ, label(champ, opts), group, opts, %{
        avg_gold_diff_at_10: avg(group, & &1.gold_diff_at_10),
        avg_gold_diff_at_15: avg(group, & &1.gold_diff_at_15),
        avg_cs_diff_at_10: avg(group, & &1.cs_diff_at_10),
        avg_cs_diff_at_15: avg(group, & &1.cs_diff_at_15),
        avg_xp_diff_at_15: avg(group, & &1.xp_diff_at_15),
        avg_deaths_before_15: avg(group, & &1.deaths_before_15),
        lane_lead_rate: percent(length(ahead), length(with_gold15)),
        win_rate_when_ahead: win_rate(ahead),
        win_rate_when_behind: win_rate(behind)
      })
    end)
    |> sort_default()
  end

  @doc """
  Objectives: erste Zeile key :all (alle Spiele), danach pro Champion (key: champion_name).
  metrics: avg_dragons, avg_barons, avg_heralds, avg_turrets, first_blood_rate (Prozent),
  vision_per_min, kill_participation (Prozent).
  """
  @spec objectives(games(), keyword()) :: [Row.t()]
  def objectives(games, opts \\ []) do
    case playable(games) do
      [] ->
        []

      played ->
        per_champion =
          played
          |> Enum.group_by(& &1.champion_name)
          |> Enum.map(fn {champ, group} ->
            objectives_row(champ, label(champ, opts), group, opts)
          end)
          |> sort_default()

        [objectives_row(:all, "Alle Spiele", played, opts) | per_champion]
    end
  end

  defp objectives_row(key, label, group, opts) do
    build_row(key, label, group, opts, %{
      avg_dragons: avg(group, &(&1.dragon_takedowns || 0)),
      avg_barons: avg(group, &(&1.baron_takedowns || 0)),
      avg_heralds: avg(group, &(&1.herald_takedowns || 0)),
      avg_turrets: avg(group, &(&1.turret_takedowns || 0)),
      first_blood_rate: percent(Enum.count(group, &(&1.first_blood == true)), length(group)),
      vision_per_min: per_min(group, & &1.vision_score),
      kill_participation: avg_percent(group, & &1.kill_participation)
    })
  end

  @doc """
  Verlauf pro Patch. key: patch ("16.24"). Sortierung: Patch aufsteigend (numerisch!).
  metrics: kda.
  """
  @spec trend(games(), keyword()) :: [Row.t()]
  def trend(games, opts \\ []) do
    games
    |> playable()
    |> Enum.filter(&(is_binary(&1.patch) and &1.patch != ""))
    |> Enum.group_by(& &1.patch)
    |> Enum.sort_by(fn {patch, _group} -> {patch_sort_key(patch), patch} end)
    |> Enum.map(fn {patch, group} ->
      build_row(patch, "Patch #{patch}", group, opts, %{kda: kda(group)})
    end)
  end

  defp patch_sort_key(patch) do
    patch
    |> String.split(".")
    |> Enum.map(fn part ->
      case Integer.parse(part) do
        {int, _rest} -> int
        :error -> 0
      end
    end)
  end

  # ---------------------------------------------------------------------------
  # Helfer
  # ---------------------------------------------------------------------------

  defp playable(games), do: Enum.reject(games, &(&1.remake == true))

  defp won?(game), do: game.win == true

  defp allies(%{allies: allies}) when is_list(allies), do: allies
  defp allies(_game), do: []

  defp label(id, opts) do
    ChampionsCore.display_name(Keyword.get(opts, :champion_names, %{}), id) || "Unbekannt"
  end

  defp sort_chronologically(games) do
    Enum.sort_by(games, &(&1.started_at && DateTime.to_unix(&1.started_at, :microsecond)))
  end

  defp build_row(key, label, group, opts, metrics) do
    games = length(group)
    wins = Enum.count(group, &won?/1)

    %Row{
      key: key,
      label: label,
      games: games,
      wins: wins,
      losses: games - wins,
      win_rate: percent(wins, games) || 0.0,
      confidence: Float.round(wilson_lower_bound(wins, games) * 100, 1),
      low_sample: games < Keyword.get(opts, :min_games, 3),
      metrics: metrics
    }
  end

  defp sort_default(rows), do: Enum.sort_by(rows, &{-&1.confidence, -&1.games, &1.key})

  defp win_rate([]), do: nil
  defp win_rate(group), do: percent(Enum.count(group, &won?/1), length(group))

  defp percent(_part, 0), do: nil
  defp percent(part, total), do: Float.round(part / total * 100, 1)

  defp avg(group, fun) do
    case group |> Enum.map(fun) |> Enum.filter(&is_number/1) do
      [] -> nil
      values -> Float.round(Enum.sum(values) / length(values), 1)
    end
  end

  defp avg_percent(group, fun) do
    avg(group, fn game ->
      value = fun.(game)
      if is_number(value), do: value * 100, else: nil
    end)
  end

  defp kda(group) do
    kills = sum(group, & &1.kills)
    deaths = sum(group, & &1.deaths)
    assists = sum(group, & &1.assists)
    Float.round((kills + assists) / max(deaths, 1), 2)
  end

  defp per_min(group, fun) do
    minutes = sum(group, & &1.duration_seconds) / 60

    if minutes > 0, do: Float.round(sum(group, fun) / minutes, 1), else: nil
  end

  defp sum(group, fun), do: group |> Enum.map(fun) |> Enum.filter(&is_number/1) |> Enum.sum()
end
