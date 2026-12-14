defmodule ElixirLolCode.InsightsUiFixtures do
  @moduledoc "Testhilfen für Insights-Shell und -UI: PlayerGames und Rows von Hand bauen."

  alias ElixirLolCode.Insights.Row
  alias ElixirLolCode.Matches.PlayerGame

  @doc "Ein PlayerGame für PUUID-ME (passt zu `RiotFake`s account.json)."
  def player_game(n, attrs \\ []) do
    started_at = DateTime.add(~U[2026-11-02 18:00:00Z], n * 3600, :second)

    struct!(
      %PlayerGame{
        match_id: "EUW1_#{n}",
        puuid: "PUUID-ME",
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1",
        queue_id: 420,
        patch: "16.24",
        started_at: started_at,
        ended_at: DateTime.add(started_at, 1800, :second),
        duration_seconds: 1800,
        team_id: 100,
        team_position: "MIDDLE",
        champion_name: "Ahri",
        win: true,
        kills: 5,
        deaths: 2,
        assists: 7,
        cs: 200,
        gold: 11_000,
        champion_damage: 20_000,
        damage_share: 0.25,
        kill_participation: 0.6,
        vision_score: 20,
        opponent_puuid: "PUUID-OPP",
        opponent_champion_name: "Zed",
        gold_diff_at_10: 100,
        gold_diff_at_15: 300,
        cs_diff_at_10: 5,
        cs_diff_at_15: 10,
        xp_diff_at_10: 50,
        xp_diff_at_15: 120,
        deaths_before_15: 0,
        allies: [
          %{
            puuid: "PUUID-DUO",
            game_name: "Duo",
            champion_name: "Lee Sin",
            team_position: "JUNGLE"
          }
        ],
        enemies: [
          %{puuid: "PUUID-OPP", game_name: "Opp", champion_name: "Zed", team_position: "MIDDLE"}
        ]
      },
      attrs
    )
  end

  @doc "Eine Row mit plausiblen Defaults."
  def row(key, label, attrs \\ []) do
    games = Keyword.get(attrs, :games, 10)
    wins = Keyword.get(attrs, :wins, 6)

    struct!(
      %Row{
        key: key,
        label: label,
        games: games,
        wins: wins,
        losses: games - wins,
        win_rate: if(games > 0, do: Float.round(wins * 100 / games, 1), else: 0.0),
        confidence: 31.3,
        low_sample: games < 3,
        metrics: %{}
      },
      Keyword.drop(attrs, [:games, :wins])
    )
  end
end
