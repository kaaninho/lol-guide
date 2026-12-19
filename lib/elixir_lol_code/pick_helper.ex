defmodule ElixirLolCode.PickHelper do
  @moduledoc """
  Imperative Shell des Pick-Helfers: Welcher Champion gegen einen bekannten Lane-Gegner?
  Mischt die eigene Historie mit den Meta-Duellen (Silber/Gold) – Logik in
  `PickHelper.Core`.

  Keine Riot-Anfragen: eigene Spiele aus dem `MatchStore` (oder schon geladen übergeben),
  Meta-Werte aus `Meta` (Cache/SQLite).
  """

  alias ElixirLolCode.{Champions, Meta}
  alias ElixirLolCode.PickHelper.{Core, Result}
  alias ElixirLolCode.Ports.MatchStore

  @queue_id 420

  @doc """
  Pick-Helfer für den Spieler `puuid` gegen `opponent` (Option `role`: `teamPosition`,
  `""`/`nil` = automatisch). Lädt die eigenen Solo/Duo-Spiele.
  """
  @spec suggest(String.t(), String.t(), keyword()) :: Result.t()
  def suggest(puuid, opponent, opts \\ []) do
    games = MatchStore.impl().player_games(puuid, queue_id: @queue_id)
    for_games(games, opponent, opts)
  end

  @doc "Wie `suggest/3`, mit bereits geladenen eigenen Spielen."
  @spec for_games([ElixirLolCode.Matches.PlayerGame.t()], String.t(), keyword()) :: Result.t()
  def for_games(games, opponent, opts \\ []) do
    chosen = Keyword.get(opts, :role)
    meta_role = if chosen in [nil, ""], do: meta_role(opponent)
    {role, role_source} = Core.role(games, opponent, chosen, meta_role)

    Core.build(%{
      games: games,
      opponent: opponent,
      role: role,
      role_source: role_source,
      meta_matchups: Meta.matchups_against(opponent, role),
      names: Champions.names()
    })
  end

  defp meta_role(opponent) do
    case Meta.champion(opponent, nil) do
      %{role: role} -> role
      nil -> nil
    end
  end
end
