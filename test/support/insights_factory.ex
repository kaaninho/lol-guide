defmodule ElixirLolCode.InsightsFactory do
  @moduledoc """
  Kleine Factory für `PlayerGame`s in Insights-Tests.

  Defaults: Ahri (MIDDLE), Sieg, 5/2/5, 200 CS, 30 Minuten, Start Montag 2026-01-05 20:00 UTC,
  Patch 16.1, keine Timeline, kein Lane-Gegner, keine Mitspieler.
  `ended_at` wird aus `started_at + duration_seconds` abgeleitet, wenn nicht angegeben.
  """

  alias ElixirLolCode.Matches.PlayerGame

  @default_start ~U[2026-01-05 20:00:00Z]

  @spec game(keyword() | map()) :: PlayerGame.t()
  def game(attrs \\ []) do
    attrs = Map.new(attrs)

    base = %PlayerGame{
      match_id: "EUW1_#{System.unique_integer([:positive, :monotonic])}",
      puuid: "me",
      game_name: "Me",
      tag_line: "EUW",
      platform: "euw1",
      queue_id: 420,
      patch: "16.1",
      started_at: @default_start,
      duration_seconds: 1800,
      team_id: 100,
      team_position: "MIDDLE",
      champion_name: "Ahri",
      win: true,
      kills: 5,
      deaths: 2,
      assists: 5,
      cs: 200,
      gold: 10_000,
      champion_damage: 20_000,
      damage_share: 0.25,
      kill_participation: 0.5,
      vision_score: 30
    }

    game = struct!(base, attrs)

    if Map.has_key?(attrs, :ended_at) or is_nil(game.started_at) or
         is_nil(game.duration_seconds) do
      game
    else
      %{game | ended_at: DateTime.add(game.started_at, game.duration_seconds, :second)}
    end
  end

  @doc "Mitspieler-Map wie in `PlayerGame.allies`."
  @spec mate(String.t(), keyword()) :: PlayerGame.teammate()
  def mate(champion_name, attrs \\ []) do
    Map.merge(
      %{
        puuid: "puuid-" <> champion_name,
        game_name: nil,
        champion_name: champion_name,
        team_position: "UTILITY"
      },
      Map.new(attrs)
    )
  end
end
