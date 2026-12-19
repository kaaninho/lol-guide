defmodule ElixirLolCode.PostGame do
  @moduledoc """
  Imperative Shell der Spielauswertung („Post-Game-Review“, Core: `PostGame.Core`).

  Lädt ausschließlich lokal – gespeicherte Spiele, Timeline und Roh-Match (`MatchStore`),
  abgeleitete Lane-Phasen (`LaneStore`) und Builds (`BuildStore`), Meta-Werte (`Meta`, Cache)
  und statische Daten (Data Dragon, gecacht). **Keine Riot-Anfragen.** Lane-Phase und Build
  des ausgewerteten Spiels werden bei Bedarf aus Timeline/Roh-Match abgeleitet, aber nicht
  gespeichert (das bleibt `LaneDetails`/`Builds` überlassen).

  - `latest_review/1` – Auswertung des jüngsten Spiels (ohne Remakes)
  - `review/2` – Auswertung eines bestimmten gespeicherten Spiels
  - `find_player/2` – getrackter Spieler zu Riot-ID + Plattform (ohne Riot-Anfrage)
  - `request_sync/1`, `sync_delay_ms/0` – Sync nach Spielende (Übersicht)
  """

  alias ElixirLolCode.{Champions, Meta, StaticData, Sync}
  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.LaneDetails.Core, as: LaneCore
  alias ElixirLolCode.Matches.{PlayerGame, TrackedPlayer}
  alias ElixirLolCode.Ports.{BuildStore, LaneStore, MatchStore}
  alias ElixirLolCode.PostGame.{Core, Review}
  alias ElixirLolCode.Profiles.Core, as: ProfilesCore

  @queue_id 420
  @fallback_version "16.24.1"
  @default_sync_delay_ms :timer.minutes(2)

  @doc "Auswertung des jüngsten gespeicherten Spiels (ohne Remakes)."
  @spec latest_review(String.t()) :: {:ok, Review.t()} | {:error, :no_games}
  def latest_review(puuid) do
    games = games(puuid)

    case Core.latest_game(games) do
      nil -> {:error, :no_games}
      game -> {:ok, build_review(game, games)}
    end
  end

  @doc "Auswertung eines gespeicherten Solo/Duo-Spiels des Spielers."
  @spec review(String.t(), String.t()) :: {:ok, Review.t()} | {:error, :not_found}
  def review(puuid, match_id) do
    games = games(puuid)

    case Enum.find(games, &(&1.match_id == match_id)) do
      nil -> {:error, :not_found}
      game -> {:ok, build_review(game, games)}
    end
  end

  @doc """
  Getrackter Spieler zu Riot-ID (`"Name#TAG"`) und Plattform – nur aus der Datenbank,
  ohne Riot-Anfrage (nur getrackte Spieler haben gespeicherte Spiele).
  """
  @spec find_player(String.t(), String.t()) ::
          {:ok, TrackedPlayer.t()} | {:error, :invalid_riot_id | :not_tracked}
  def find_player(riot_id, platform) do
    with {:ok, {name, tag}} <- ProfilesCore.parse_riot_id(riot_id) do
      case MatchStore.impl().find_tracked_player(name, tag, platform) do
        %TrackedPlayer{} = player -> {:ok, player}
        nil -> {:error, :not_tracked}
      end
    end
  end

  @doc """
  Stößt nach Spielende einen Incremental-Sync an (über den Rate-Limiter wie jeder Sync),
  damit das neue Spiel und seine Auswertung ohne Warten erscheinen.
  """
  @spec request_sync(String.t()) :: :ok | {:error, :not_tracked}
  def request_sync(puuid), do: Sync.sync_now(puuid)

  @doc """
  Wartezeit zwischen erkanntem Spielende und Sync (Riot stellt das Match erst kurz nach
  Spielende bereit). Config `:post_game, sync_delay_ms` (Default 2 Minuten).
  """
  @spec sync_delay_ms() :: non_neg_integer()
  def sync_delay_ms do
    :elixir_lol_code
    |> Application.get_env(:post_game, [])
    |> Keyword.get(:sync_delay_ms, @default_sync_delay_ms)
  end

  @doc "Nach Spielende automatisch syncen? Config `:post_game, enabled` (Default `true`)."
  @spec auto_sync?() :: boolean()
  def auto_sync? do
    :elixir_lol_code |> Application.get_env(:post_game, []) |> Keyword.get(:enabled, true)
  end

  @doc "Siehe `PostGame.Core.game_ended?/2`."
  @spec game_ended?(atom() | nil, atom() | nil) :: boolean()
  defdelegate game_ended?(previous, new), to: Core

  @doc "Zahl als Text (siehe `PostGame.Core.format/3`)."
  @spec format(number() | nil, non_neg_integer(), keyword()) :: String.t()
  defdelegate format(value, decimals \\ 0, opts \\ []), to: Core

  # ---------------------------------------------------------------------------

  defp games(puuid), do: MatchStore.impl().player_games(puuid, queue_id: @queue_id)

  defp build_review(%PlayerGame{remake: true} = game, _games),
    do: Core.review(game, %{names: Champions.names(), fallback_version: default_version()})

  defp build_review(%PlayerGame{} = game, games) do
    store = MatchStore.impl()
    version = Core.version(game, default_version())
    role = if game.team_position in [nil, ""], do: nil, else: game.team_position
    opponent = game.opponent_champion_name
    timeline = Map.get(store.raw_timelines([game.match_id]), game.match_id)

    Core.review(game, %{
      history: games,
      lane_game: lane_game(game, timeline),
      lane_history: LaneStore.impl().lane_games(game.puuid, champion_name: game.champion_name),
      build: build(game, timeline),
      meta_matchup: Meta.matchup(game.champion_name, role, opponent),
      meta_champion: Meta.champion(game.champion_name, role),
      meta_builds: Meta.builds(game.champion_name, role, opponent: opponent),
      items: StaticData.items(version),
      runes: StaticData.runes(version),
      names: Champions.names(),
      fallback_version: default_version()
    })
  end

  defp lane_game(game, timeline) do
    case LaneCore.derive(game, timeline) do
      {:ok, lane_game} -> lane_game
      {:skip, _reason} -> nil
    end
  end

  # Abgeleiteter Build aus dem BuildStore, sonst einmalig aus Roh-Match + Timeline.
  defp build(game, timeline) do
    stored =
      game.puuid
      |> BuildStore.impl().builds(champion_name: game.champion_name)
      |> Enum.find(&(&1.match_id == game.match_id))

    stored || derive_build(game, timeline)
  end

  defp derive_build(game, timeline) do
    case Map.get(MatchStore.impl().raw_matches([game.match_id]), game.match_id) do
      nil ->
        nil

      raw_match ->
        case BuildsCore.derive(game, raw_match, timeline) do
          {:ok, build} -> build
          {:error, _reason} -> nil
        end
    end
  end

  defp default_version,
    do: Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)
end
