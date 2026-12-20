defmodule ElixirLolCodeWeb.InsightsComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsUiFixtures

  alias ElixirLolCode.Insights.Report
  alias ElixirLolCode.PickHelper.{Counter, Pick}
  alias ElixirLolCode.PickHelper.Result, as: PickResult
  alias ElixirLolCodeWeb.InsightsComponents, as: C

  test "overview shows games, record and win rate" do
    html =
      render_component(&C.overview/1,
        report: %Report{games: 20, wins: 12, losses: 8, win_rate: 60.0}
      )

    assert html =~ "20"
    assert html =~ "12S 8N"
    assert html =~ "60,0 %"
    assert html =~ "Vorsichtige Winrate"
  end

  test "overview with zero games does not divide by zero" do
    assert render_component(&C.overview/1, report: %Report{}) =~ "0,0 %"
  end

  test "rows_table de-emphasizes low sample rows and shows games" do
    rows = [
      row("Ahri", "Ahri",
        games: 12,
        wins: 8,
        confidence: 39.1,
        metrics: %{kill_participation: 62.5, damage_share: 27.3}
      ),
      row("Zed", "Zed", games: 2, wins: 2, low_sample: true, confidence: 34.2)
    ]

    html = render_component(&C.champion_pool/1, rows: rows)
    doc = LazyHTML.from_fragment(html)

    assert html =~ "66,7 %"
    assert html =~ "39,1 %"
    assert html =~ "62,5 %"
    assert html =~ "27,3 %"
    assert doc |> LazyHTML.query("tr[data-low-sample=true]") |> Enum.count() == 1
    assert doc |> LazyHTML.query("tr[data-low-sample=true]") |> LazyHTML.text() =~ "wenige Spiele"
    assert doc |> LazyHTML.query("tr[data-low-sample=false]") |> LazyHTML.text() =~ "12"
  end

  test "empty tables show a hint" do
    assert render_component(&C.lane_phase/1, rows: []) =~ "Keine Spiele mit Timeline-Daten"
  end

  test "matchups show diffs" do
    rows = [
      row({"Ahri", "Zed"}, "Ahri vs. Zed", metrics: %{avg_gold_diff_at_15: 250.5, kda: 3.2})
    ]

    html = render_component(&C.matchups/1, rows: rows)
    assert html =~ "Ahri vs. Zed"
    assert html =~ "+250,5"
  end

  test "rows_table shows the top 10 and a toggle, plus the hidden hint" do
    rows = for n <- 1..13, do: row("C#{n}", "Champ #{n}", games: 20 - n)

    html = render_component(&C.champion_pool/1, rows: rows, hidden: 2)
    doc = LazyHTML.from_fragment(html)

    assert doc |> LazyHTML.query("#champion-pool-table tbody tr") |> Enum.count() == 10

    assert doc |> LazyHTML.query("#champion-pool-table-toggle") |> LazyHTML.text() =~
             "+3 weitere anzeigen"

    assert html =~ "2 Zeilen mit weniger Spielen ausgeblendet"

    html = render_component(&C.champion_pool/1, rows: rows, expanded: true)
    doc = LazyHTML.from_fragment(html)
    assert doc |> LazyHTML.query("#champion-pool-table tbody tr") |> Enum.count() == 13
    assert html =~ "Weniger anzeigen"

    refute render_component(&C.champion_pool/1, rows: Enum.take(rows, 3)) =~ "anzeigen"
  end

  test "collapsible shows title and summary parts in their own tones" do
    html =
      render_component(&C.collapsible/1,
        id: "lane-phase",
        title: "Lane & Phase",
        summary: [
          %{tone: :positive, text: "Stärkste Lane-Phase: Fizz (Gold@15 +1022)"},
          %{tone: :negative, text: "Schwächste: Briar (Gold@15 -400)"}
        ],
        inner_block: [%{inner_block: fn _, _ -> "Inhalt" end}]
      )

    assert html =~ "<details"
    assert html =~ "Lane &amp; Phase"

    doc = LazyHTML.from_fragment(html)

    assert doc |> LazyHTML.query(~s|#lane-phase-summary [data-tone="positive"]|) |> text() ==
             "Stärkste Lane-Phase: Fizz (Gold@15 +1022)"

    assert doc |> LazyHTML.query(~s|#lane-phase-summary [data-tone="negative"]|) |> text() ==
             "Schwächste: Briar (Gold@15 -400)"
  end

  test "summary tiles colour each part separately with a neutral separator" do
    parts = fn tone_texts ->
      Enum.map(tone_texts, fn {tone, text} -> %{tone: tone, text: text} end)
    end

    neutral = [%{tone: :neutral, text: "Zu wenige Spiele"}]

    summary = %{
      champion_pool:
        parts.(
          positive: "Stärkster Pool-Champion: Pyke 70 %",
          negative: "Schwächster: Briar 24 %"
        ),
      objectives: parts.(neutral: "Pro Spiel Ø 1,2 Drachen", neutral: "First Blood in 23 %")
    }

    summary =
      Enum.reduce(
        ~w(learning_curve matchups lane_phase deaths team tilt time_of_day game_length trend)a,
        summary,
        &Map.put(&2, &1, neutral)
      )

    html = render_component(&C.summary_tiles/1, summary: summary, path_fun: &"/?tab=#{&1}")
    doc = LazyHTML.from_fragment(html)

    pool = LazyHTML.query(doc, "#summary-champion_pool")
    tile_class = pool |> LazyHTML.attribute("class") |> hd()
    refute tile_class =~ "emerald"
    refute tile_class =~ "rose"

    assert pool |> LazyHTML.query(".text-emerald-300") |> text() ==
             "Stärkster Pool-Champion: Pyke 70 %"

    assert pool |> LazyHTML.query(".text-rose-300") |> text() == "Schwächster: Briar 24 %"
    assert pool |> LazyHTML.query(~s|[aria-hidden="true"].text-slate-500|) |> text() == "·"

    objectives = LazyHTML.query(doc, "#summary-objectives")
    assert objectives |> LazyHTML.query("[data-tone]") |> Enum.count() == 2
    assert objectives |> LazyHTML.query(".text-emerald-300, .text-rose-300") |> Enum.count() == 0

    assert objectives |> LazyHTML.query(~s|[data-tone="neutral"].text-slate-300|) |> Enum.count() ==
             2
  end

  defp text(nodes), do: nodes |> LazyHTML.text() |> String.trim()

  test "pick helper shows the pool with combined score and the counters" do
    blended = %ElixirLolCode.Meta.Blended{value: 51.7, own_weight: 0.13}

    result = %PickResult{
      opponent: "Yasuo",
      role: "TOP",
      role_source: :meta,
      meta?: true,
      picks: [
        %Pick{
          champion: "Garen",
          opponent: "Yasuo",
          score: 53.6,
          own_wins: 2,
          own_games: 3,
          meta_win_rate: 52.1,
          meta_games: 380,
          matchup: blended,
          own_weight: 0.13,
          meta_weight: 0.87,
          champion_games: 30,
          comfort: 1.9
        }
      ],
      counters: [
        %Counter{
          champion: "Malphite",
          opponent: "Yasuo",
          role: "TOP",
          meta_win_rate: 56.1,
          meta_games: 412,
          score: 55.8
        }
      ]
    }

    html =
      render_component(&C.pick_helper/1,
        result: result,
        enemy: "Yasuo",
        names: %{"Garen" => "Garen"},
        version: "16.24.1"
      )

    doc = LazyHTML.from_fragment(html)
    [pick] = doc |> LazyHTML.query("#pick-suggestions li") |> Enum.to_list()
    assert LazyHTML.text(pick) =~ "≈ 54 %"
    assert LazyHTML.text(pick) =~ "du 2/1 · Meta 52 % (380) · Comfort +1,9 (30 Spiele)"
    assert html =~ "img/champion/Garen.png"
    assert html =~ "Gewicht: eigene Spiele 13 % · Meta 87 %"
    assert html =~ "häufigste Meta-Rolle von Yasuo"

    [counter] = doc |> LazyHTML.query("#pick-counters li") |> Enum.to_list()
    text = counter |> LazyHTML.text() |> String.replace(~r/\s+/, " ")
    assert text =~ "Malphite vs. Yasuo 56 % (412 Spiele) – du: 0 Spiele"

    refute html =~ "pick-no-meta"
  end

  test "pick helper hints at missing meta data and empty pools" do
    html =
      render_component(&C.pick_helper/1,
        result: %PickResult{opponent: "Yasuo", role: "TOP", meta?: false},
        enemy: "Yasuo",
        version: "16.24.1"
      )

    assert html =~ "pick-no-meta"
    assert html =~ "pick-empty"
    refute html =~ "pick-counters"

    assert render_component(&C.pick_helper/1, result: nil, version: "16.24.1") =~
             "Wähle den Champion deines Lane-Gegners"
  end

  test "win rate bars render one bar per row with height and tooltip" do
    rows = [
      row(20, "20 Uhr", games: 4, wins: 3),
      row(21, "21 Uhr", games: 2, wins: 0, low_sample: true)
    ]

    html = render_component(&C.time_of_day/1, hours: rows, weekdays: [])
    assert html =~ "height: 75.0%"
    assert html =~ "height: 0.0%"
    assert html =~ "20 Uhr: 75,0 % Winrate, 4 Spiele"
    assert html =~ "Noch keine Daten."
  end

  test "tilt shows session count" do
    sessions = [row(1, "1. Spiel", metrics: %{sessions: 7})]
    html = render_component(&C.tilt/1, tilt: [row(0, "Keine")], sessions: sessions)
    assert html =~ "7 Sessions"
  end

  test "other sections render their rows" do
    assert render_component(&C.objectives/1,
             rows: [row(:all, "Alle Spiele", metrics: %{avg_dragons: 2.4})]
           ) =~ "2,4"

    assert render_component(&C.trend/1, rows: [row("16.24", "16.24", metrics: %{kda: 3.0})]) =~
             "16.24"

    assert render_component(&C.game_length/1,
             rows: [row(:early, "unter 25 min", metrics: %{avg_minutes: 21.3})]
           ) =~ "21,3"

    html =
      render_component(&C.synergies/1,
        synergies: [row("Lee Sin", "Lee Sin")],
        duo_partners: [row("PUUID-DUO", "Duo")]
      )

    assert html =~ "Lee Sin"
    assert html =~ "Duo"
  end

  test "empty state links to the profile" do
    html = render_component(&C.empty_state/1, profile_path: "/summoners/euw1/Faker Fan-EUW")
    assert html =~ "Noch keine Spiele gespeichert"
    assert html =~ "Profilseite"
  end
end
