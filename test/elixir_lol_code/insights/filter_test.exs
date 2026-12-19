defmodule ElixirLolCode.Insights.FilterTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsUiFixtures

  alias ElixirLolCode.Insights.Filter

  @now ~U[2026-12-19 12:00:00Z]

  describe "from_params/1 and to_params/1" do
    test "defaults for empty or invalid params" do
      assert Filter.from_params(%{}) == %Filter{}

      assert Filter.from_params(%{
               "champion" => "  ",
               "role" => "CARRY",
               "period" => "year",
               "min" => "7",
               "q" => ""
             }) == %Filter{}
    end

    test "parses valid values and round-trips" do
      params = %{
        "champion" => "Ahri",
        "role" => "MIDDLE",
        "period" => "30d",
        "min" => "10",
        "q" => "zed"
      }

      filter = Filter.from_params(params)

      assert filter == %Filter{
               champion: "Ahri",
               role: "MIDDLE",
               period: :last_30_days,
               min_games: 10,
               search: "zed"
             }

      assert Filter.to_params(filter) == params
      assert Filter.to_params(%Filter{}) == %{}
      assert Filter.from_params(%{"period" => "patch"}).period == :current_patch
    end
  end

  describe "filter_games/3" do
    setup do
      games = [
        player_game(1, started_at: ~U[2026-12-10 18:00:00Z], patch: "16.24"),
        player_game(2,
          started_at: ~U[2026-10-01 18:00:00Z],
          patch: "16.9",
          champion_name: "Syndra"
        ),
        player_game(3,
          started_at: ~U[2026-12-18 18:00:00Z],
          patch: "16.24",
          team_position: "TOP"
        ),
        player_game(4, started_at: nil, patch: nil)
      ]

      %{games: games}
    end

    defp ids(games), do: Enum.map(games, & &1.match_id)

    test "no filter keeps everything", %{games: games} do
      assert Filter.filter_games(games, %Filter{}, @now) == games
    end

    test "by champion and role", %{games: games} do
      assert ids(Filter.filter_games(games, %Filter{champion: "Syndra"}, @now)) == ["EUW1_2"]
      assert ids(Filter.filter_games(games, %Filter{role: "TOP"}, @now)) == ["EUW1_3"]

      assert Filter.filter_games(games, %Filter{champion: "Syndra", role: "TOP"}, @now) == []
    end

    test "last 30 days drops old games and games without start", %{games: games} do
      assert ids(Filter.filter_games(games, %Filter{period: :last_30_days}, @now)) ==
               ["EUW1_1", "EUW1_3"]
    end

    test "current patch compares patches numerically", %{games: games} do
      assert Filter.current_patch(games) == "16.24"

      assert Filter.current_patch([player_game(1, patch: "16.9"), player_game(2, patch: "16.10")]) ==
               "16.10"

      assert ids(Filter.filter_games(games, %Filter{period: :current_patch}, @now)) ==
               ["EUW1_1", "EUW1_3"]

      assert Filter.filter_games(
               [player_game(1, patch: nil)],
               %Filter{period: :current_patch},
               @now
             ) ==
               []
    end

    test "own_champions/1 lists unique champions", %{games: games} do
      assert Filter.own_champions(games) == ["Ahri", "Syndra"]
    end
  end

  describe "visible_rows/3" do
    setup do
      rows = [
        row("Ahri", "Ahri", games: 12),
        row("Zed", "Zed", games: 2),
        row("Syndra", "Syndra", games: 3),
        row(:all, "Alle Spiele", games: 1)
      ]

      %{rows: rows}
    end

    defp keys({rows, hidden}), do: {Enum.map(rows, & &1.key), hidden}

    test "hides rows below the minimum and counts them", %{rows: rows} do
      assert keys(Filter.visible_rows(rows, %Filter{})) == {["Ahri", "Syndra"], 2}
      assert keys(Filter.visible_rows(rows, %Filter{min_games: 10})) == {["Ahri"], 3}

      assert keys(Filter.visible_rows(rows, %Filter{min_games: 1})) ==
               {Enum.map(rows, & &1.key), 0}
    end

    test "keep and opt-outs", %{rows: rows} do
      assert keys(Filter.visible_rows(rows, %Filter{min_games: 10}, keep: [:all])) ==
               {["Ahri", :all], 2}

      assert keys(Filter.visible_rows(rows, %Filter{min_games: 10}, min_games: false)) ==
               {Enum.map(rows, & &1.key), 0}
    end

    test "search matches labels case-insensitively", %{rows: rows} do
      filter = %Filter{min_games: 1, search: "SYN"}
      assert keys(Filter.visible_rows(rows, filter)) == {["Syndra"], 0}
      assert keys(Filter.visible_rows(rows, %{filter | min_games: 5})) == {[], 1}

      assert keys(Filter.visible_rows(rows, filter, search: false)) ==
               {Enum.map(rows, & &1.key), 0}
    end
  end
end
