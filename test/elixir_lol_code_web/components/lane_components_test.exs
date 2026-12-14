defmodule ElixirLolCodeWeb.LaneComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias ElixirLolCodeWeb.LaneComponents, as: C

  defp points(avgs) do
    avgs
    |> Enum.with_index(1)
    |> Enum.map(fn {avg, minute} -> %{minute: minute, avg: avg, games: 6} end)
  end

  describe "diff_chart/1" do
    test "draws a polyline through all points and scales to a round value" do
      avgs = [0.0, 10.0, -40.0, 120.0, 340.0] ++ List.duplicate(nil, 10)
      html = render_component(&C.diff_chart/1, points: points(avgs), metric: "gold")
      doc = LazyHTML.from_fragment(html)

      assert doc |> LazyHTML.query("polyline") |> Enum.count() == 1
      assert doc |> LazyHTML.query("circle") |> Enum.count() == 5
      # max |Ø| = 340 → Skala ±500
      assert html =~ "+500"
      assert html =~ "-500"
      assert html =~ "Minute 5: +340 Gold (6 Spiele)"
      assert html =~ "fill-rose-400"
    end

    test "fades points with few games and uses a minimum scale" do
      points = [
        %{minute: 1, avg: 1.5, games: 2} | for(m <- 2..15, do: %{minute: m, avg: nil, games: 0})
      ]

      html = render_component(&C.diff_chart/1, points: points, metric: "cs")

      assert html =~ "opacity-40"
      assert html =~ "+5"
      assert html =~ "+1,5 CS"
      refute html =~ "<polyline"
    end

    test "shows a hint without data" do
      html =
        render_component(&C.diff_chart/1, points: points(List.duplicate(nil, 15)), metric: "xp")

      assert html =~ "Keine Timeline-Daten"
    end
  end

  test "deaths_by_minute/1 scales bars to the largest bucket" do
    buckets = for m <- 0..14, do: %{minute: m, deaths: if(m == 6, do: 4, else: rem(m, 2))}
    html = render_component(&C.deaths_by_minute/1, buckets: buckets)

    assert html =~ "height: 72px"
    assert html =~ "height: 18px"
    assert html =~ "Minute 6–7: 4 Tode"
  end

  test "death_map/1 places deaths with flipped y and marks ganks" do
    deaths = [
      %{at_ms: 390_000, x: 1000, y: 2000, killer_champion: "MonkeyKing", participants: 2},
      %{at_ms: 65_000, x: 7000, y: 7000, killer_champion: nil, participants: 1},
      %{at_ms: 70_000, x: nil, y: nil, killer_champion: "Zed", participants: 1}
    ]

    html =
      render_component(&C.death_map/1,
        deaths: deaths,
        map_url: "https://example.test/map11.png",
        names: %{"MonkeyKing" => "Wukong"}
      )

    doc = LazyHTML.from_fragment(html)

    assert doc |> LazyHTML.query("circle") |> Enum.count() == 2
    assert doc |> LazyHTML.query(~s|circle[data-gank="true"][cy="13000"]|) |> Enum.count() == 1
    assert html =~ "6:30 – Wukong (2 Beteiligte)"
    assert html =~ "1:05 – Turm/Vasallen (1 Beteiligte)"
    assert html =~ ~s|href="https://example.test/map11.png"|
  end

  test "number formatting uses a German comma" do
    assert C.number(nil) == "–"
    assert C.number(3) == "3"
    assert C.number(2.0) == "2"
    assert C.number(1.25) == "1,3"
    assert C.signed(12.5) == "+12,5"
    assert C.signed(-3) == "-3"
    assert C.signed(nil) == "–"
    assert C.metric_label("xp") == "XP"
  end
end
