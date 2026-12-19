defmodule ElixirLolCode.PickHelper do
  @moduledoc """
  Imperative Shell des Pick-Helfers: Welcher Champion gegen einen bekannten Lane-Gegner?
  Mischt die eigene Historie mit den Meta-Duellen (Silber/Gold) – Logik in
  `PickHelper.Core`.

  Keine Riot-Anfragen: eigene Spiele aus dem `MatchStore` (oder schon geladen übergeben),
  Meta-Werte aus `Meta` (Cache/SQLite).
  """

  alias ElixirLolCode.{Champions, Meta, Notes, StaticData}
  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.PickHelper.{Card, Core, MatchupCard, Result}
  alias ElixirLolCode.Ports.{BuildStore, DeathStore, MatchStore}

  @fallback_version "16.24.1"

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

  @doc """
  Matchup-Karte eines Vorschlags (`PickHelper.Card`): `champion` gegen `opponent` in `role`
  für den Spieler `puuid`. Option `kind`: `:pick` (Default) oder `:counter`.

  Liest nur, was schon lokal liegt: eigene Spiele, Notizen, abgeleitete Builds und Tode
  (nichts wird neu abgeleitet), Meta-Duell und Meta-Builds, Item-Katalog (gecacht). Keine
  Riot-Anfragen.
  """
  @spec matchup_card(String.t(), String.t(), String.t(), String.t() | nil, keyword()) ::
          %{card: MatchupCard.t(), version: String.t()}
  def matchup_card(puuid, champion, opponent, role, opts \\ []) do
    games = MatchStore.impl().player_games(puuid, queue_id: @queue_id)
    builds = BuildStore.impl().builds(puuid, champion_name: champion)
    version = BuildsCore.ddragon_version(builds, default_version())

    match_ids =
      for game <- games,
          game.team_position == role,
          same?(game.opponent_champion_name, opponent),
          do: game.match_id

    game_deaths =
      if match_ids == [],
        do: %{},
        else:
          puuid
          |> DeathStore.impl().game_deaths(match_ids: match_ids)
          |> Map.new(&{&1.match_id, &1})

    card =
      Card.build(%{
        kind: Keyword.get(opts, :kind, :pick),
        champion: champion,
        opponent: opponent,
        role: role,
        games: games,
        meta_matchup: Meta.matchup(champion, role, opponent),
        notes: Notes.for_matchup(puuid, champion, opponent),
        builds: builds,
        items: StaticData.items(version),
        meta_builds: Meta.builds(champion, role, opponent: opponent),
        game_deaths: game_deaths,
        names: Champions.names()
      })

    %{card: card, version: version}
  end

  defp same?(a, b) when is_binary(a) and is_binary(b),
    do: String.downcase(a) == String.downcase(b)

  defp same?(_a, _b), do: false

  defp default_version,
    do: Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)
end
