defmodule ElixirLolCode.Matchups do
  @moduledoc """
  Imperative Shell der Matchup-Karte im Live-Spiel.

  Lädt alles aus der lokalen Datenbank – keine Riot-Aufrufe: gespeicherte Solo/Duo-Spiele
  (`MatchStore`), Lane-Details (`LaneDetails`, fehlende werden lokal aus gespeicherten
  Timelines abgeleitet) und Builds (`Builds`/`BuildStore`, ebenso) plus die statischen
  Daten (`StaticData`, gecacht) und übergibt sie an `Matchups.Core`. Dazu die Meta-Werte
  des Duells (`Meta.matchup/3`, Rolle = die mit den meisten Duellen).
  """

  require Logger

  alias ElixirLolCode.{Builds, Champions, LaneDetails, Meta, StaticData}
  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.LiveGame.Game
  alias ElixirLolCode.Matchups.{Card, Core, Opponent}
  alias ElixirLolCode.Ports.{BuildStore, MatchStore}

  @queue_id 420
  @fallback_version "16.24.1"

  @type static :: %{version: String.t(), items: map(), runes: map(), spells: map()}

  @doc "Auswählbare Gegner-Champions eines Live-Spiels (siehe `Core.opponents/1`)."
  @spec opponents(Game.t()) :: [Opponent.t()]
  defdelegate opponents(game), to: Core

  @doc "Per Heuristik bestimmter Lane-Gegner (siehe `Core.default_opponent/1`)."
  @spec default_opponent([Opponent.t()]) :: String.t() | nil
  defdelegate default_opponent(opponents), to: Core

  @doc "Prüft eine Gegner-Auswahl (siehe `Core.select_opponent/2`)."
  @spec select_opponent([Opponent.t()], term()) :: String.t() | nil
  defdelegate select_opponent(opponents, champion_id), to: Core

  @doc """
  Matchup-Karte des Spielers `puuid` mit `champion` gegen `opponent` (Data-Dragon-IDs) plus
  die statischen Daten für Icons. Leitet vorher fehlende Lane-Details und Builds lokal ab;
  schlägt das fehl, wird mit den vorhandenen weitergerechnet.
  """
  @spec card(String.t(), String.t(), String.t()) :: %{card: Card.t(), static: static()}
  def card(puuid, champion, opponent) do
    derive(puuid)

    games = MatchStore.impl().player_games(puuid, queue_id: @queue_id)
    builds = BuildStore.impl().builds(puuid, [])
    static = static_data(BuildsCore.ddragon_version(builds, default_version()))

    card =
      Core.card(%{
        champion: champion,
        opponent: opponent,
        games: games,
        lane_games: LaneDetails.lane_games(puuid),
        builds: builds,
        items: static.items,
        runes: static.runes,
        spells: static.spells,
        champion_names: Champions.names()
      })
      |> Core.put_meta(Meta.matchup(champion, nil, opponent))

    %{card: card, static: static}
  end

  defp derive(puuid) do
    with {:error, reason} <- LaneDetails.derive_missing(puuid) do
      Logger.warning("Matchup card: lane derivation for #{puuid} failed: #{inspect(reason)}")
    end

    with {:error, reason} <- Builds.derive_missing(puuid) do
      Logger.warning("Matchup card: build derivation for #{puuid} failed: #{inspect(reason)}")
    end
  end

  defp static_data(version) do
    %{
      version: version,
      items: StaticData.items(version),
      runes: StaticData.runes(version),
      spells: StaticData.summoner_spells(version)
    }
  end

  defp default_version,
    do: Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)
end
