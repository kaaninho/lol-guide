defmodule ElixirLolCode.PoolPlanner do
  @moduledoc """
  Imperative Shell des Pool-Planers: Welche 2–3 Champions decken zusammen die meisten
  Gegner deiner Rolle ab? Logik in `PoolPlanner.Core`.

  Keine Riot-Anfragen: eigene Spiele werden übergeben (oder aus dem `MatchStore` geladen),
  Meta-Pickraten aus `MetaBoard.tier_list/1`, Meta-Duelle aus `Meta.matchups_against/2`
  (je Gegner eine Abfrage, gecacht).
  """

  alias ElixirLolCode.{Meta, MetaBoard}
  alias ElixirLolCode.PoolPlanner.{Core, Plan}
  alias ElixirLolCode.Ports.MatchStore

  @queue_id 420

  @doc "Pool-Plan für den Spieler `puuid` (Option `role`, sonst Hauptrolle)."
  @spec plan(String.t(), keyword()) :: Plan.t()
  def plan(puuid, opts \\ []) do
    puuid
    |> MatchStore.impl().player_games(queue_id: @queue_id)
    |> for_games(opts)
  end

  @doc """
  Wie `plan/2`, mit bereits geladenen eigenen Spielen. Option `role`: `teamPosition` oder
  `nil`/`""` (= Hauptrolle).
  """
  @spec for_games([ElixirLolCode.Matches.PlayerGame.t()], keyword()) :: Plan.t()
  def for_games(games, opts \\ []) do
    {role, role_source} = Core.role(games, Keyword.get(opts, :role))

    case role do
      nil ->
        Core.plan(%{games: games, role: nil, opponents: []})

      role ->
        list = MetaBoard.tier_list(role: role)

        pick_rates =
          for row <- list.rows ++ list.low_sample_rows, is_number(row.pick_rate), into: %{} do
            {row.champion, row.pick_rate}
          end

        opponents = Core.opponents(games, role, pick_rates)

        Core.plan(%{
          games: games,
          role: role,
          role_source: role_source,
          opponents: opponents,
          meta_matchups: Enum.flat_map(opponents, &Meta.matchups_against(&1.champion, role)),
          meta_games: list.counted_games
        })
    end
  end

  @doc "Kurzfazit-Teile `[%{tone, text}]` für die Kachel im Überblick (`nil` = wird berechnet)."
  @spec summary(Plan.t() | nil, %{optional(String.t()) => String.t()}) :: [
          %{tone: atom(), text: String.t()}
        ]
  defdelegate summary(plan, names), to: Core
end
