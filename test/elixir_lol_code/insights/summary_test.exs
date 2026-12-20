defmodule ElixirLolCode.Insights.SummaryTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsUiFixtures

  alias ElixirLolCode.Insights.{Core, Report, Summary}

  # Row mit echter vorsichtiger Winrate (Wilson), damit die Auswahl realistisch ist.
  defp r(key, label, games, wins, attrs \\ []) do
    row(
      key,
      label,
      [
        games: games,
        wins: wins,
        confidence: Float.round(Core.wilson_lower_bound(wins, games) * 100, 1)
      ] ++
        attrs
    )
  end

  defp text(parts), do: Enum.map_join(parts, " · ", & &1.text)
  defp tones(parts), do: Enum.map(parts, & &1.tone)

  test "empty report → one neutral part for every section" do
    summary = Summary.build(%Report{})

    assert Map.keys(summary) |> Enum.sort() == Enum.sort(Summary.sections())

    for {_section, parts} <- summary do
      assert [%{tone: :neutral, text: "Zu wenige Spiele" <> _}] = parts
    end
  end

  test "champion pool prefers the cautious win rate over lucky streaks" do
    report = %Report{
      champion_pool: [
        r("Pyke", "Pyke", 12, 12),
        r("Lux", "Lux", 2, 2),
        r("Zed", "Zed", 20, 6)
      ]
    }

    parts = Summary.build(report).champion_pool

    # Gemischte Kachel: das Lob ist grün, die Schwäche rot.
    assert parts == [
             %{tone: :positive, text: "Stärkster Pool-Champion: Pyke 100 % (12 Spiele)"},
             %{tone: :negative, text: "Schwächster: Zed 30 % (20 Spiele)"}
           ]

    refute text(parts) =~ "Lux"
  end

  test "hardest matchup uses the cautious loss rate and the minimum games" do
    report = %Report{
      matchups: [
        r({"Ahri", "Zed"}, "Ahri vs. Zed", 10, 7),
        r({"Yasuo", "Gwen"}, "Yasuo vs. Gwen", 5, 1),
        r({"Ahri", "Fizz"}, "Ahri vs. Fizz", 1, 0)
      ]
    }

    parts = Summary.build(report).matchups

    assert parts == [
             %{tone: :positive, text: "Bestes Matchup: Ahri vs. Zed 70 % (10 Spiele)"},
             %{tone: :negative, text: "Schwierigstes Matchup: Yasuo vs. Gwen 20 % (5 Spiele)"}
           ]

    refute text(parts) =~ "Fizz"

    assert text(Summary.build(report, min_games: 20).matchups) =~ "Zu wenige Spiele"
  end

  test "tilt warns after a loss streak with a clear drop" do
    report = %Report{
      win_rate: 52.0,
      tilt: [
        r(0, "Nach 0 Niederlagen", 200, 110),
        r(1, "Nach 1 Niederlagen", 90, 45),
        r(2, "Nach 2 Niederlagen", 100, 41),
        r(3, "Nach 3+ Niederlagen", 4, 0)
      ]
    }

    assert Summary.build(report).tilt == [
             %{
               tone: :negative,
               text: "Tilt: nach 2 Niederlagen in Folge nur 41 %, 100 Spiele – Pause machen"
             }
           ]
  end

  test "no tilt when the win rate holds up after losses" do
    report = %Report{
      win_rate: 50.0,
      tilt: [r(0, "Nach 0 Niederlagen", 100, 50), r(1, "Nach 1 Niederlagen", 40, 20)]
    }

    assert [%{tone: :positive, text: text}] = Summary.build(report).tilt
    assert text =~ "Kein Tilt erkennbar: nach 1 Niederlage noch 50 %"
  end

  test "best time of day groups hours into three-hour windows" do
    report = %Report{
      hours: [
        r(18, "18 Uhr", 30, 18),
        r(19, "19 Uhr", 30, 17),
        r(20, "20 Uhr", 20, 10),
        r(9, "9 Uhr", 3, 3)
      ],
      weekdays: [r(7, "Sonntag", 40, 24), r(1, "Montag", 40, 16)]
    }

    parts = Summary.build(report).time_of_day
    assert tones(parts) == [:positive, :positive]
    assert text(parts) =~ "Beste Tageszeit: 18–21 Uhr (56 %, 80 Spiele)"
    assert text(parts) =~ "bester Tag: Sonntag (60 %, 40 Spiele)"
  end

  test "lane phase, team, game length, objectives and trend" do
    report = %Report{
      lane_phase: [
        r("Ahri", "Ahri", 10, 6, metrics: %{avg_gold_diff_at_15: 412.4}),
        r("Yasuo", "Yasuo", 8, 3, metrics: %{avg_gold_diff_at_15: -230.0}),
        r("Lux", "Lux", 1, 1, metrics: %{avg_gold_diff_at_15: 900.0})
      ],
      synergies: [r("Thresh", "Thresh", 21, 13)],
      duo_partners: [r("P1", "Duo", 14, 8), r("P2", "Selten", 2, 2)],
      game_length: [r(:early, "Unter 25 Min.", 50, 30), r(:late, "Über 35 Min.", 50, 20)],
      objectives: [
        r(:all, "Alle Spiele", 100, 50,
          metrics: %{avg_dragons: 1.2, avg_turrets: 2.0, first_blood_rate: 23.0}
        )
      ],
      trend: [r("16.23", "Patch 16.23", 20, 10), r("16.24", "Patch 16.24", 10, 6)]
    }

    summary = Summary.build(report)

    assert summary.lane_phase == [
             %{tone: :positive, text: "Stärkste Lane-Phase: Ahri (Gold@15 +412)"},
             %{tone: :negative, text: "Schwächste: Yasuo (Gold@15 -230)"}
           ]

    # Der häufigste Duo-Partner ist eine Kennzahl ohne Wertung.
    assert summary.team == [
             %{tone: :positive, text: "Bester Mitspieler-Champion: Thresh 62 % (21 Spiele)"},
             %{tone: :neutral, text: "Häufigster Duo-Partner: Duo 57 % (14 Spiele)"}
           ]

    assert text(summary.game_length) ==
             "Am stärksten in Spielen unter 25 Min. (60 %, 50 Spiele) · am schwächsten über 35 Min. (40 %, 50 Spiele)"

    assert tones(summary.game_length) == [:positive, :negative]

    # Nur Kennzahlen → alles neutral.
    assert summary.objectives == [
             %{tone: :neutral, text: "Pro Spiel Ø 1,2 Drachen, 2,0 Türme"},
             %{tone: :neutral, text: "First Blood in 23 % der Spiele"}
           ]

    assert summary.trend == [
             %{
               tone: :positive,
               text: "Patch 16.24: 60 %, 10 Spiele – besser als Patch 16.23 (50 %)"
             }
           ]
  end

  test "best and worst parts stay neutral when the numbers do not back the wording" do
    report = %Report{
      matchups: [
        r({"Ahri", "Zed"}, "Ahri vs. Zed", 20, 9),
        r({"Ahri", "Fizz"}, "Ahri vs. Fizz", 20, 8)
      ],
      lane_phase: [
        r("Ahri", "Ahri", 10, 6, metrics: %{avg_gold_diff_at_15: 300.0}),
        r("Yasuo", "Yasuo", 8, 3, metrics: %{avg_gold_diff_at_15: 50.0})
      ],
      game_length: [r(:early, "Unter 25 Min.", 50, 35), r(:late, "Über 35 Min.", 50, 27)]
    }

    summary = Summary.build(report)

    assert tones(summary.matchups) == [:neutral, :negative]
    assert tones(summary.lane_phase) == [:positive, :neutral]
    assert tones(summary.game_length) == [:positive, :neutral]
  end
end
