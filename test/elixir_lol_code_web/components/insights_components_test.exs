defmodule ElixirLolCodeWeb.InsightsComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsUiFixtures

  alias ElixirLolCode.Insights.Report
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

  test "matchups can be filtered by own champion" do
    rows = [
      row({"Ahri", "Zed"}, "Ahri vs. Zed", metrics: %{avg_gold_diff_at_15: 250.5, kda: 3.2}),
      row({"Syndra", "Zed"}, "Syndra vs. Zed")
    ]

    html = render_component(&C.matchups/1, rows: rows, champion: "Ahri")
    assert html =~ "Ahri vs. Zed"
    assert html =~ "+250,5"
    refute html =~ "Syndra vs. Zed"

    assert render_component(&C.matchups/1, rows: rows, champion: nil) =~ "Syndra vs. Zed"
    assert C.matchup_champions(rows) == ["Ahri", "Syndra"]
  end

  test "pick suggestions are ranked and show metrics" do
    rows = [
      row("Ahri", "Ahri",
        games: 6,
        wins: 5,
        confidence: 43.6,
        metrics: %{avg_gold_diff_at_15: -120.0, overall_win_rate: 55.0}
      ),
      row("Lux", "Lux", games: 1, wins: 1, low_sample: true)
    ]

    html = render_component(&C.pick_suggestions/1, rows: rows, enemy: "Zed")
    doc = LazyHTML.from_fragment(html)

    assert [first, second] = doc |> LazyHTML.query("#pick-suggestions li") |> Enum.to_list()
    assert LazyHTML.text(first) =~ "Ahri"
    assert LazyHTML.text(first) =~ "-120,0"
    assert LazyHTML.text(first) =~ "55,0 %"
    assert LazyHTML.text(second) =~ "wenige Spiele"

    assert render_component(&C.pick_suggestions/1, rows: [], enemy: "Zed") =~
             "Keine Spiele gegen Zed"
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
