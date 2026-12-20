defmodule ElixirLolCode.PickHelper do
  @moduledoc """
  Imperative Shell des Pick-Helfers: Welcher Champion gegen einen bekannten Lane-Gegner?
  Mischt die eigene Historie mit den Meta-Duellen (Silber/Gold) – Logik in
  `PickHelper.Core`.

  Keine Riot-Anfragen: eigene Spiele aus dem `MatchStore` (oder schon geladen übergeben),
  Meta-Werte aus `Meta` (Cache/SQLite).
  """

  alias ElixirLolCode.{Champions, Meta, MetaBoard, Notes, StaticData}
  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.PickHelper.{Blind, Card, Core, MatchupCard, Result}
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

  @doc """
  Blind-Pick-Hilfe (`PickHelper.Blind`), solange der Lane-Gegner unbekannt ist: Gegner-
  Vorhersage und sicherste Picks aus dem eigenen Pool. Optionen:

  - `role`: `teamPosition`; `""`/`nil` = deine Hauptrolle
  - `excluded`: gebannte/gepickte Champions (fallen aus der Gegner-Verteilung)
  - `unavailable`: nicht wählbare Champions (fallen aus den Kandidaten)
  - `focus`: gehoverter/gewählter Champion
  - `pick_rates`: `%{champion => Prozent}` (sonst aus `MetaBoard.tier_list/1`), `names`

  Liest nur lokal: je wahrscheinlichem Gegner ein `Meta.matchups_against/2` (gecacht).
  """
  @spec blind([ElixirLolCode.Matches.PlayerGame.t()], keyword()) :: Blind.Result.t()
  def blind(games, opts \\ []) do
    {role, role_source} = Core.role(games, nil, Keyword.get(opts, :role), nil)

    if role do
      pick_rates = Keyword.get_lazy(opts, :pick_rates, fn -> pick_rates(role) end)
      opponents = Blind.opponents(games, role, pick_rates, Keyword.get(opts, :excluded, []))

      Blind.build(%{
        games: games,
        role: role,
        role_source: if(role_source == :chosen, do: :chosen, else: :main_role),
        opponents: opponents,
        meta_against:
          Map.new(opponents, &{&1.champion, Meta.matchups_against(&1.champion, role)}),
        unavailable: Keyword.get(opts, :unavailable, []),
        focus: Keyword.get(opts, :focus),
        names: Keyword.get_lazy(opts, :names, &Champions.names/0),
        meta?: pick_rates != %{}
      })
    else
      %Blind.Result{}
    end
  end

  # Meta-Pickraten (Silber/Gold) aller Champions in der Rolle, auch mit wenigen Spielen.
  defp pick_rates(role) do
    list = MetaBoard.tier_list(role: role)

    for row <- list.rows ++ list.low_sample_rows, is_number(row.pick_rate), into: %{} do
      {row.champion, row.pick_rate}
    end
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

    # Builds liegen in Riot-Schreibweise („FiddleSticks“), der Vorschlag hat die Data-Dragon-ID.
    builds =
      Enum.flat_map(
        Champions.spellings(champion),
        &BuildStore.impl().builds(puuid, champion_name: &1)
      )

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
