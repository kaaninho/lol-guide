defmodule ElixirLolCode.Insights.Summary do
  @moduledoc """
  Functional Core: Kurzfazit je Bereich der Erkenntnis-Seite. Nur reine Funktionen.

  Eingabe ist ein fertiger `Insights.Report` – es wird nichts neu ausgewertet, nur aus den
  vorhandenen Zeilen ausgewählt und formuliert. Regeln:

  - Nur Zeilen mit mindestens `min_games` Spielen (Default 5) kommen in Frage
    (Tilt: `tilt_min_games`, Default 10).
  - „Bester“ = höchste vorsichtige Winrate (`confidence`, Wilson-Untergrenze), dann mehr Spiele.
  - „Schwierigster“ = höchste vorsichtige Niederlagenquote (Wilson-Untergrenze der Niederlagen),
    damit ein 0/1 nicht als schlimmstes Matchup gilt.
  - Zu wenig Daten → neutraler Text, keine Aussage.

  Ausgabe: `%{bereich => %{tone: :positive | :negative | :neutral, text: String.t()}}` mit den
  Bereichen `:matchups`, `:champion_pool`, `:lane_phase`, `:team`, `:game_length`,
  `:time_of_day`, `:tilt`, `:objectives`, `:trend`.
  """

  alias ElixirLolCode.Insights.Core
  alias ElixirLolCode.Insights.{Report, Row}

  @type tone :: :positive | :negative | :neutral
  @type line :: %{tone: tone(), text: String.t()}
  @type t :: %{atom() => line()}

  @sections [
    :matchups,
    :champion_pool,
    :lane_phase,
    :team,
    :game_length,
    :time_of_day,
    :tilt,
    :objectives,
    :trend
  ]

  @length_phrases %{early: "unter 25 Min.", mid: "von 25–35 Min.", late: "über 35 Min."}

  # Ab so viel Prozentpunkten unter dem Normalwert gilt eine Niederlagenserie als Tilt.
  @tilt_drop 5.0

  @doc "Alle Bereiche, für die ein Fazit erzeugt wird."
  @spec sections() :: [atom()]
  def sections, do: @sections

  @doc "Kurzfazit für alle Bereiche (Optionen: `min_games`, `tilt_min_games`)."
  @spec build(Report.t(), keyword()) :: t()
  def build(%Report{} = report, opts \\ []) do
    min = Keyword.get(opts, :min_games, 5)
    tilt_min = Keyword.get(opts, :tilt_min_games, 10)

    %{
      matchups: matchups(report.matchups, min),
      champion_pool: champion_pool(report.champion_pool, min),
      lane_phase: lane_phase(report.lane_phase, min),
      team: team(report.synergies, report.duo_partners, min),
      game_length: game_length(report.game_length, min),
      time_of_day: time_of_day(report.hours, report.weekdays, min),
      tilt: tilt(report.tilt, report.sessions, report.win_rate, tilt_min),
      objectives: objectives(report.objectives, min),
      trend: trend(report.trend, min)
    }
  end

  # ---------------------------------------------------------------------------
  # Bereiche
  # ---------------------------------------------------------------------------

  defp matchups(rows, min) do
    case {best(rows, min), worst(rows, min)} do
      {nil, nil} ->
        too_few(min)

      {best, worst} ->
        parts = [
          best && "Bestes Matchup: #{stat(best)}",
          worst && worst != best && "Schwierigstes Matchup: #{stat(worst)}"
        ]

        line(if(worst && worst.win_rate < 50, do: :negative, else: :positive), parts)
    end
  end

  defp champion_pool(rows, min) do
    case {best(rows, min), worst(rows, min)} do
      {nil, nil} ->
        too_few(min)

      {best, worst} ->
        line(:positive, [
          "Stärkster Pool-Champion: #{stat(best)}",
          worst && worst != best && worst.win_rate < 50 && "Schwächster: #{stat(worst)}"
        ])
    end
  end

  defp lane_phase(rows, min) do
    rows = rows |> enough(min) |> Enum.filter(&is_number(&1.metrics[:avg_gold_diff_at_15]))

    case rows do
      [] ->
        too_few(min)

      rows ->
        strongest = Enum.max_by(rows, &{&1.metrics.avg_gold_diff_at_15, &1.games})
        weakest = Enum.min_by(rows, &{&1.metrics.avg_gold_diff_at_15, -&1.games})

        line(if(weakest.metrics.avg_gold_diff_at_15 < 0, do: :negative, else: :positive), [
          "Stärkste Lane-Phase: #{strongest.label} (Gold@15 #{signed(strongest.metrics.avg_gold_diff_at_15)})",
          weakest != strongest &&
            "Schwächste: #{weakest.label} (Gold@15 #{signed(weakest.metrics.avg_gold_diff_at_15)})"
        ])
    end
  end

  defp team(synergies, duo_partners, min) do
    synergy = best(synergies, min)
    duo = duo_partners |> enough(min) |> List.first()

    if synergy || duo do
      line(:positive, [
        synergy && "Bester Mitspieler-Champion: #{stat(synergy)}",
        duo && "Häufigster Duo-Partner: #{stat(duo)}"
      ])
    else
      too_few(min)
    end
  end

  defp game_length(rows, min) do
    case {best(rows, min), worst(rows, min)} do
      {nil, nil} ->
        too_few(min)

      {best, worst} ->
        line(:positive, [
          best && "Am stärksten in Spielen #{@length_phrases[best.key]} (#{rate_games(best)})",
          worst && worst != best &&
            "am schwächsten #{@length_phrases[worst.key]} (#{rate_games(worst)})"
        ])
    end
  end

  defp time_of_day(hours, weekdays, min) do
    window = hours |> hour_windows() |> best(min)
    day = best(weekdays, min)

    if window || day do
      line(:positive, [
        window && "Beste Tageszeit: #{window.label} (#{rate_games(window)})",
        day && "bester Tag: #{day.label} (#{rate_games(day)})"
      ])
    else
      too_few(min)
    end
  end

  # Stunden zu 3-Stunden-Fenstern (0–3, 3–6, …, 21–24 Uhr) zusammenfassen.
  defp hour_windows(hours) do
    hours
    |> Enum.group_by(&(div(&1.key, 3) * 3))
    |> Enum.map(fn {start, rows} ->
      games = rows |> Enum.map(& &1.games) |> Enum.sum()
      wins = rows |> Enum.map(& &1.wins) |> Enum.sum()

      %Row{
        key: start,
        label: "#{start}–#{start + 3} Uhr",
        games: games,
        wins: wins,
        losses: games - wins,
        win_rate: Float.round(wins * 100 / games, 1),
        confidence: Float.round(Core.wilson_lower_bound(wins, games) * 100, 1),
        low_sample: false
      }
    end)
  end

  defp tilt(tilt_rows, session_rows, overall, min) do
    baseline =
      case Enum.find(tilt_rows, &(&1.key == 0)) do
        %Row{games: games, win_rate: rate} when games >= min -> rate
        _ -> overall
      end

    after_losses =
      tilt_rows |> enough(min) |> Enum.filter(&(&1.key >= 1)) |> Enum.sort_by(& &1.key)

    tilted =
      Enum.find(after_losses, &(&1.win_rate < 50 and &1.win_rate <= baseline - @tilt_drop))

    late_session =
      session_rows
      |> enough(min)
      |> Enum.find(&(&1.key == 5 and &1.win_rate < 50 and &1.win_rate <= baseline - @tilt_drop))

    session_part = late_session && "ab Spiel 5 einer Session nur #{rate_games(late_session)}"

    cond do
      tilted ->
        line(:negative, [
          "Tilt: #{streak_phrase(tilted.key)} nur #{rate_games(tilted)} – Pause machen",
          session_part
        ])

      late_session ->
        line(:negative, ["Lange Sessions: #{session_part} – rechtzeitig aufhören"])

      after_losses != [] ->
        first = hd(after_losses)

        line(:positive, [
          "Kein Tilt erkennbar: #{streak_phrase(first.key)} noch #{rate_games(first)}"
        ])

      true ->
        too_few(min)
    end
  end

  defp streak_phrase(1), do: "nach 1 Niederlage"
  defp streak_phrase(3), do: "nach 3+ Niederlagen in Folge"
  defp streak_phrase(n), do: "nach #{n} Niederlagen in Folge"

  defp objectives(rows, min) do
    case Enum.find(rows, &(&1.key == :all)) do
      %Row{games: games, metrics: metrics} when games >= min ->
        line(:neutral, [
          "Pro Spiel Ø #{decimal(metrics[:avg_dragons])} Drachen, " <>
            "#{decimal(metrics[:avg_turrets])} Türme",
          is_number(metrics[:first_blood_rate]) &&
            "First Blood in #{percent(metrics[:first_blood_rate])} der Spiele"
        ])

      _ ->
        too_few(min)
    end
  end

  defp trend(rows, min) do
    case rows |> enough(min) |> Enum.reverse() do
      [] ->
        too_few(min)

      [latest] ->
        line(:neutral, ["#{latest.label}: #{rate_games(latest)}"])

      [latest, previous | _] ->
        diff = latest.win_rate - previous.win_rate

        {tone, word} =
          cond do
            diff >= 3 -> {:positive, "besser als"}
            diff <= -3 -> {:negative, "schlechter als"}
            true -> {:neutral, "ähnlich wie"}
          end

        line(tone, [
          "#{latest.label}: #{rate_games(latest)} – #{word} #{previous.label} " <>
            "(#{percent(previous.win_rate)})"
        ])
    end
  end

  # ---------------------------------------------------------------------------
  # Helfer
  # ---------------------------------------------------------------------------

  defp enough(rows, min), do: Enum.filter(rows, &(&1.games >= min))

  defp best(rows, min) do
    case enough(rows, min) do
      [] -> nil
      rows -> Enum.max_by(rows, &{&1.confidence, &1.games})
    end
  end

  defp worst(rows, min) do
    case enough(rows, min) do
      [] -> nil
      rows -> Enum.max_by(rows, &{Core.wilson_lower_bound(&1.losses, &1.games), &1.games})
    end
  end

  defp too_few(min) do
    %{tone: :neutral, text: "Zu wenige Spiele für ein Fazit (mindestens #{min} pro Eintrag)."}
  end

  defp line(tone, parts) do
    %{tone: tone, text: parts |> Enum.filter(&is_binary/1) |> Enum.join(" · ")}
  end

  defp stat(row), do: "#{row.label} #{percent(row.win_rate)} (#{games(row.games)})"
  defp rate_games(row), do: "#{percent(row.win_rate)}, #{games(row.games)}"

  defp games(1), do: "1 Spiel"
  defp games(n), do: "#{n} Spiele"

  defp percent(value), do: "#{round(value)} %"

  defp decimal(nil), do: "–"

  defp decimal(value),
    do: value |> Kernel./(1) |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")

  defp signed(value) when value > 0, do: "+#{round(value)}"
  defp signed(value), do: "#{round(value)}"
end
