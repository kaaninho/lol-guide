defmodule ElixirLolCode.Insights.LearningCurve.Champion do
  @moduledoc """
  Lernkurve EINES eigenen Champions (siehe `Insights.LearningCurve`).

  - `overall`: `Insights.Row` über alle ausgewählten Spiele des Champions (key = Champion-ID)
  - `buckets`: `Insights.Row`s je Erfahrungsstufe (key `{von, bis}`, `bis` = `nil` für „51+“)
  - `points`: je ausgewähltem Spiel `%{n, win, moving_win_rate}` (n = n-tes Spiel auf dem
    Champion, `moving_win_rate` = gleitende Winrate in Prozent oder `nil` vor dem ersten Fenster)
  - `assessment`: `%{status, played_in, tone, text}`
  """
  @enforce_keys [:key, :label]
  defstruct [:key, :label, :overall, buckets: [], points: [], assessment: nil]

  @type status :: :too_few | :learning | :settled | :plateau
  @type point :: %{n: pos_integer(), win: boolean(), moving_win_rate: float() | nil}
  @type assessment :: %{
          status: status(),
          played_in: pos_integer() | nil,
          tone: :positive | :negative | :neutral,
          text: String.t()
        }
  @type t :: %__MODULE__{
          key: String.t(),
          label: String.t(),
          overall: ElixirLolCode.Insights.Row.t(),
          buckets: [ElixirLolCode.Insights.Row.t()],
          points: [point()],
          assessment: assessment()
        }
end

defmodule ElixirLolCode.Insights.LearningCurve do
  @moduledoc """
  Functional Core: Lernkurve pro Champion. Nur reine Funktionen.

  Eingabe: die GESAMTE gespeicherte Historie (`history`) und die nach den globalen Filtern
  ausgewählten Spiele (`selection`, Teilmenge der Historie). Spiele werden je Champion über die
  ganze Historie chronologisch nummeriert (n-tes Spiel auf dem Champion, ab dem ersten
  gespeicherten Spiel, ohne Remakes) – Filter verändern also nicht die Nummer eines Spiels, sie
  wählen nur aus, welche Spiele in Stufen, Kurve und Einschätzung eingehen.

  Regeln der Einschätzung (pro Champion, Spiele = ausgewählte Spiele):
  - `:too_few`: weniger als 5 Spiele → neutraler Text.
  - `:learning`: weniger als 10 Spiele.
  - `:settled` („eingespielt nach ~N Spielen“): Wendepunkt N, an dem sich die Spiele davor
    (mindestens 5, Winrate unter dem Gesamtschnitt) und die Spiele ab N (mindestens 15, Winrate
    ≥ Gesamtschnitt) statistisch am deutlichsten unterscheiden (größter z-Wert des
    Zwei-Stichproben-Tests, mindestens 1,65). Nach N muss mindestens ein Viertel aller Spiele
    liegen – so gewinnt nicht eine kurze Glückssträhne am Ende. Zusätzlich darf die Winrate ab jeder späteren
    Stelle (solange noch mindestens 15 Spiele folgen) nicht mehr als 10 Punkte unter den
    Gesamtschnitt fallen. Gemessen wird die Winrate von N bis heute – der gleitende Schnitt über
    5 Spiele schwankt zu stark (0–100 %) und dient nur dem Diagramm.
  - `:learning` (steigender Trend): letzte m Spiele mindestens 10 Punkte besser als die m davor
    (m = min(10, Spiele / 2)).
  - `:plateau`: ab 30 Spielen, wenn die letzten 20 Spiele nicht mindestens 5 Punkte besser sind
    als die Spiele davor.
  - sonst `:learning` (gleitender Schnitt noch nicht stabil auf dem Gesamtschnitt).

  Gesamtschnitt = Winrate der gesamten Historie (alle Champions, ohne Filter).
  """

  alias ElixirLolCode.Champions.Core, as: ChampionsCore
  alias ElixirLolCode.Insights.{Core, Filter, Row}
  alias ElixirLolCode.Insights.LearningCurve.Champion
  alias ElixirLolCode.Matches.PlayerGame

  # Erfahrungsstufen {von, bis}; `nil` = offen.
  @buckets [{1, 3}, {4, 6}, {7, 10}, {11, 20}, {21, 35}, {36, 50}, {51, nil}]
  @window 5

  @min_curve_games 5
  @min_assessment_games 10
  @tolerance 10.0
  @min_before 5
  @min_after 15
  # … und mindestens dieser Anteil aller Spiele muss nach dem Wendepunkt liegen.
  @min_after_share 0.25
  # Mindest-z-Wert (Zwei-Stichproben-Test der Winraten davor/danach), ~95 % einseitig.
  @min_z 1.65
  @rise 10.0
  @plateau_games 30
  @plateau_span 20
  @plateau_rise 5.0

  @new_games 5
  @habit_from 11
  @min_compare_games 10
  @compare_gap 5.0

  defstruct champions: [], baseline_win_rate: nil, new_vs_habit: nil

  @type part :: %{tone: :positive | :negative | :neutral, text: String.t()}
  @type line :: [part()]
  @type t :: %__MODULE__{
          champions: [Champion.t()],
          baseline_win_rate: float() | nil,
          new_vs_habit: %{
            new: Row.t() | nil,
            habit: Row.t() | nil,
            tone: atom(),
            text: String.t()
          }
        }

  @doc "Erfahrungsstufen als `{von, bis}` (`bis` = `nil` für offen)."
  @spec buckets() :: [{pos_integer(), pos_integer() | nil}]
  def buckets, do: @buckets

  @doc "Fenstergröße der gleitenden Winrate."
  @spec window() :: pos_integer()
  def window, do: @window

  @doc """
  Lernkurve aller Champions der Auswahl. Optionen: `champion_names` (Labels), `min_games`
  (Default 3, `low_sample` der Zeilen). Champions nach Spielen absteigend, dann Label.
  """
  @spec build([PlayerGame.t()], [PlayerGame.t()], keyword()) :: t()
  def build(history, selection, opts \\ []) do
    numbered = number_games(history)
    baseline = rate(Enum.map(numbered, &elem(&1, 1)))
    selected = selected(numbered, selection)

    champions =
      selected
      |> Enum.group_by(fn {_n, game} -> game.champion_name end)
      |> Enum.map(fn {champ, entries} -> champion(champ, entries, baseline, opts) end)
      |> Enum.sort_by(&{-&1.overall.games, &1.label})

    %__MODULE__{
      champions: champions,
      baseline_win_rate: baseline,
      new_vs_habit: new_vs_habit(selected, opts)
    }
  end

  @doc """
  Nummeriert die Spiele (ohne Remakes) je Champion chronologisch: `[{n, game}]`, n ab 1.
  Gleichstand bzw. fehlendes `started_at`: nach `match_id` (Spiele ohne Startzeit zuletzt).
  Ausgabe chronologisch über alle Champions.
  """
  @spec number_games([PlayerGame.t()]) :: [{pos_integer(), PlayerGame.t()}]
  def number_games(games) do
    {numbered, _counts} =
      games
      |> Enum.reject(&(&1.remake == true))
      |> Enum.sort_by(&{start_key(&1), &1.match_id})
      |> Enum.map_reduce(%{}, fn game, counts ->
        n = Map.get(counts, game.champion_name, 0) + 1
        {{n, game}, Map.put(counts, game.champion_name, n)}
      end)

    numbered
  end

  defp start_key(%{started_at: %DateTime{} = at}), do: {0, DateTime.to_unix(at, :microsecond)}
  defp start_key(_game), do: {1, 0}

  @doc "Stufe `{von, bis}` für die n-te Partie."
  @spec bucket_for(pos_integer()) :: {pos_integer(), pos_integer() | nil}
  def bucket_for(n),
    do: Enum.find(@buckets, fn {from, to} -> n >= from and (to == nil or n <= to) end)

  @doc """
  Gleitende Winrate (Prozent, 1 Nachkommastelle) über die letzten `window` Ergebnisse;
  `nil` für die ersten `window - 1` Einträge.
  """
  @spec moving_average([boolean()], pos_integer()) :: [float() | nil]
  def moving_average(results, window \\ @window) do
    averages =
      results
      |> Enum.chunk_every(window, 1, :discard)
      |> Enum.map(fn chunk -> Float.round(Enum.count(chunk, & &1) * 100 / window, 1) end)

    List.duplicate(nil, min(window - 1, length(results))) ++ averages
  end

  @doc """
  Sichtbare Champions nach Mindestspielen und Suche (wie `Filter.visible_rows/3` auf den
  Gesamtzeilen) → `{champions, hidden}`.
  """
  @spec visible([Champion.t()], Filter.t()) :: {[Champion.t()], non_neg_integer()}
  def visible(champions, %Filter{} = filter) do
    {rows, hidden} = champions |> Enum.map(& &1.overall) |> Filter.visible_rows(filter)
    keys = MapSet.new(rows, & &1.key)
    {Enum.filter(champions, &MapSet.member?(keys, &1.key)), hidden}
  end

  @doc """
  Kurzfazit für den Überblick: Vergleich neue vs. eingespielte Champions und der am schnellsten
  eingespielte Champion; zu wenig Daten → neutraler Text. Liefert Teilaussagen mit eigenem Ton
  (Vergleich je nach Ergebnis, schnellster Champion positiv).
  """
  @spec summary(t()) :: line()
  def summary(%__MODULE__{} = curve) do
    compare = curve.new_vs_habit
    compare? = compare.new != nil and compare.habit != nil

    fastest =
      curve.champions
      |> Enum.filter(&(&1.assessment.status == :settled))
      |> Enum.min_by(&{&1.assessment.played_in, -&1.overall.games}, fn -> nil end)

    fastest_text =
      fastest &&
        "Am schnellsten eingespielt: #{fastest.label} (nach ca. #{fastest.assessment.played_in} Spielen)"

    cond do
      compare? ->
        [%{tone: compare.tone, text: compare.text}] ++
          if(fastest_text, do: [%{tone: :positive, text: fastest_text}], else: [])

      fastest ->
        [%{tone: :positive, text: fastest_text <> "."}]

      true ->
        [
          %{
            tone: :neutral,
            text:
              "Zu wenige Spiele für eine Lernkurve (mindestens #{@min_assessment_games} " <>
                "Spiele auf einem Champion)."
          }
        ]
    end
  end

  # ---------------------------------------------------------------------------
  # Pro Champion
  # ---------------------------------------------------------------------------

  defp selected(numbered, selection) do
    ids = MapSet.new(selection, & &1.match_id)
    Enum.filter(numbered, fn {_n, game} -> MapSet.member?(ids, game.match_id) end)
  end

  defp champion(champ, entries, baseline, opts) do
    entries = Enum.sort_by(entries, &elem(&1, 0))
    label = label(champ, opts)
    results = Enum.map(entries, fn {_n, game} -> won?(game) end)

    points =
      entries
      |> Enum.zip(moving_average(results))
      |> Enum.map(fn {{n, game}, ma} -> %{n: n, win: won?(game), moving_win_rate: ma} end)

    %Champion{
      key: champ,
      label: label,
      overall: row(champ, label, Enum.map(entries, &elem(&1, 1)), opts),
      buckets: bucket_rows(entries, opts),
      points: points,
      assessment: assess(label, entries, points, baseline)
    }
  end

  defp bucket_rows(entries, opts) do
    grouped = Enum.group_by(entries, fn {n, _game} -> bucket_for(n) end, &elem(&1, 1))

    for {from, to} = bucket <- @buckets, games = Map.get(grouped, bucket), games != nil do
      pool = games |> Core.champion_pool(opts) |> hd()
      lane = games |> Core.lane_phase(opts) |> List.first(%Row{key: nil, label: ""})

      %{
        pool
        | key: bucket,
          label: bucket_label(from, to),
          metrics: %{
            kda: pool.metrics[:kda],
            avg_deaths: pool.metrics[:avg_deaths],
            cs_per_min: pool.metrics[:cs_per_min],
            avg_gold_diff_at_15: lane.metrics[:avg_gold_diff_at_15],
            avg_cs_diff_at_10: lane.metrics[:avg_cs_diff_at_10]
          }
      }
    end
  end

  defp bucket_label(from, nil), do: "Spiel #{from}+"
  defp bucket_label(from, to), do: "Spiel #{from}–#{to}"

  # ---------------------------------------------------------------------------
  # Einschätzung
  # ---------------------------------------------------------------------------

  defp assess(label, entries, points, baseline) do
    count = length(entries)

    cond do
      count < @min_curve_games ->
        assessment(
          :too_few,
          nil,
          :neutral,
          "Zu wenige Spiele mit #{label} für eine Lernkurve " <>
            "(#{count} von mindestens #{@min_curve_games})."
        )

      count < @min_assessment_games ->
        assessment(
          :learning,
          nil,
          :neutral,
          "Mit #{label} noch in der Lernphase – erst #{count} Spiele " <>
            "(Einschätzung ab #{@min_assessment_games})."
        )

      true ->
        assess_curve(label, entries, points, baseline)
    end
  end

  defp assess_curve(label, entries, points, baseline) do
    games = Enum.map(entries, &elem(&1, 1))
    compare = comparison(label, entries)
    played_in = played_in(points, baseline)
    {recent, previous} = recent_split(games)
    rise = rate(recent) - rate(previous)

    cond do
      played_in != nil ->
        sentence(
          compare,
          label,
          :settled,
          played_in,
          :positive,
          "eingespielt nach ca. #{played_in} Spielen"
        )

      rise >= @rise ->
        sentence(
          compare,
          label,
          :learning,
          nil,
          :neutral,
          "noch in der Lernphase, zuletzt im Aufwind (letzte #{length(recent)} Spiele: " <>
            "#{percent(rate(recent))}, davor #{percent(rate(previous))})"
        )

      plateau?(games) ->
        last = Enum.take(games, -@plateau_span)

        sentence(
          compare,
          label,
          :plateau,
          nil,
          :neutral,
          "Plateau, seit #{@plateau_span} Spielen kein Anstieg " <>
            "(letzte #{@plateau_span} Spiele: #{percent(rate(last))})"
        )

      true ->
        sentence(
          compare,
          label,
          :learning,
          nil,
          :neutral,
          "noch in der Lernphase – der gleitende Schnitt liegt noch nicht stabil auf deinem " <>
            "Gesamtschnitt (#{percent(baseline)})"
        )
    end
  end

  defp sentence(nil, label, status, played_in, tone, phrase),
    do: assessment(status, played_in, tone, "Mit #{label}: #{phrase}.")

  defp sentence(compare, _label, status, played_in, tone, phrase),
    do: assessment(status, played_in, tone, "#{compare} – #{phrase}.")

  defp assessment(status, played_in, tone, text),
    do: %{status: status, played_in: played_in, tone: tone, text: text}

  # Wendepunkt N (Spielnummer): Spiele davor unter, Spiele ab N über dem Gesamtschnitt, mit dem
  # größten Abstand; danach muss die Winrate ab jeder Stelle stabil bleiben (siehe @moduledoc).
  defp played_in(_points, nil), do: nil

  defp played_in(points, baseline) do
    results = Enum.map(points, &{&1.n, if(&1.win, do: 1, else: 0)})
    total = length(results)
    wins = results |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    # {n, Siege davor, Spiele davor} je Position
    {prefixes, _} =
      Enum.map_reduce(results, {0, 0}, fn {n, w}, {pw, pc} -> {{n, pw, pc}, {pw + w, pc + 1}} end)

    suffix_rate = fn pw, pc -> (wins - pw) / (total - pc) * 100 end

    candidates =
      for {n, pw, pc} <- prefixes,
          pc >= @min_before,
          total - pc >= max(@min_after, ceil(total * @min_after_share)),
          before = pw / pc * 100,
          after_n = suffix_rate.(pw, pc),
          before < baseline,
          after_n >= baseline,
          z = z_score(pw, pc, wins - pw, total - pc),
          z >= @min_z,
          do: {n, z, pc}

    case Enum.max_by(candidates, &elem(&1, 1), fn -> nil end) do
      nil ->
        nil

      {n, _gap, pc} ->
        stable? =
          prefixes
          |> Enum.drop(pc)
          |> Enum.filter(fn {_n, _pw, c} -> total - c >= @min_after end)
          |> Enum.all?(fn {_n, pw, c} -> suffix_rate.(pw, c) >= baseline - @tolerance end)

        if stable?, do: n
    end
  end

  # z-Wert für „Winrate danach > Winrate davor“ (gepoolte Varianz); größer = deutlicher.
  defp z_score(wins_a, count_a, wins_b, count_b) do
    pooled = (wins_a + wins_b) / (count_a + count_b)
    variance = pooled * (1 - pooled) * (1 / count_a + 1 / count_b)

    if variance > 0, do: (wins_b / count_b - wins_a / count_a) / :math.sqrt(variance), else: 0.0
  end

  defp recent_split(games) do
    m = min(10, div(length(games), 2))
    {earlier, recent} = Enum.split(games, -m)
    {recent, Enum.take(earlier, -m)}
  end

  defp plateau?(games) when length(games) < @plateau_games, do: false

  defp plateau?(games) do
    {before, last} = Enum.split(games, -@plateau_span)
    rate(last) - rate(before) < @plateau_rise
  end

  # „Mit Yasuo stieg deine Winrate von 38 % (Spiel 1–10) auf 61 % (ab Spiel 21)“ – nur wenn
  # beide Abschnitte mindestens 5 ausgewählte Spiele haben.
  defp comparison(label, entries) do
    early = for {n, game} <- entries, n <= 10, do: game

    {late_from, late} =
      Enum.find_value([21, 11], {nil, []}, fn from ->
        games = for {n, game} <- entries, n >= from, do: game
        length(games) >= @min_curve_games && {from, games}
      end)

    if length(early) >= @min_curve_games and late_from != nil do
      from = rate(early)
      to = rate(late)

      early_text = "#{percent(from)} (Spiel 1–10)"
      late_text = "#{percent(to)} (ab Spiel #{late_from})"

      cond do
        to - from >= 3 -> "Mit #{label} stieg deine Winrate von #{early_text} auf #{late_text}"
        from - to >= 3 -> "Mit #{label} sank deine Winrate von #{early_text} auf #{late_text}"
        true -> "Mit #{label} lag deine Winrate bei #{early_text} und #{late_text}"
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Neue Champions vs. Gewohnheitspicks
  # ---------------------------------------------------------------------------

  defp new_vs_habit(selected, opts) do
    new = for {n, game} <- selected, n <= @new_games, do: game
    habit = for {n, game} <- selected, n >= @habit_from, do: game

    new_row = row(:new, "Spiel 1–#{@new_games} auf einem Champion", new, opts)
    habit_row = row(:habit, "Ab Spiel #{@habit_from} auf einem Champion", habit, opts)

    if new_row.games >= @min_compare_games and habit_row.games >= @min_compare_games do
      diff = new_row.win_rate - habit_row.win_rate

      head =
        "Deine ersten #{@new_games} Spiele auf neuen Champions: #{percent(new_row.win_rate)} " <>
          "(#{new_row.games} Spiele)"

      habit_text = "#{percent(habit_row.win_rate)} ab Spiel #{@habit_from}"

      {tone, text} =
        cond do
          diff <= -@compare_gap ->
            {:negative,
             "#{head} – mit eingespielten Champions #{habit_text}. Neue Champions lieber im Normal Game üben?"}

          diff >= @compare_gap ->
            {:positive,
             "#{head} – sogar besser als eingespielt (#{habit_text}). Neue Champions liegen dir."}

          true ->
            {:neutral, "#{head} – kaum Unterschied zu eingespielten Champions (#{habit_text})."}
        end

      %{new: new_row, habit: habit_row, tone: tone, text: text}
    else
      %{
        new: nil,
        habit: nil,
        tone: :neutral,
        text:
          "Zu wenige Spiele für den Vergleich neuer und eingespielter Champions " <>
            "(mindestens #{@min_compare_games} je Gruppe)."
      }
    end
  end

  # ---------------------------------------------------------------------------
  # Helfer
  # ---------------------------------------------------------------------------

  defp row(key, label, games, opts) do
    count = length(games)
    wins = Enum.count(games, &won?/1)

    %Row{
      key: key,
      label: label,
      games: count,
      wins: wins,
      losses: count - wins,
      win_rate: if(count > 0, do: Float.round(wins * 100 / count, 1), else: 0.0),
      confidence: Float.round(Core.wilson_lower_bound(wins, count) * 100, 1),
      low_sample: count < Keyword.get(opts, :min_games, 3)
    }
  end

  defp label(id, opts) do
    ChampionsCore.display_name(Keyword.get(opts, :champion_names, %{}), id) || "Unbekannt"
  end

  defp won?(game), do: game.win == true

  defp rate([]), do: nil

  defp rate(games) when is_list(games),
    do: Float.round(Enum.count(games, &won?/1) * 100 / length(games), 1)

  defp percent(value), do: "#{round(value)} %"
end
