defmodule ElixirLolCode.LiveCompanion do
  @moduledoc """
  Imperative Shell des Live-Begleiters (Item-Vergleich, Matchup-Spickzettel, Zweitbildschirm).
  Entscheidungen trifft `LiveCompanion.Core`.

  Keine Riot-Anfragen: der Snapshot kommt vom Aufrufer (Live Client Data API auf diesem PC),
  Items/Runen aus `StaticData` (gecacht), eigene Bilanz über `Matchups.card/3` (lokal),
  Meta über `Meta.matchup/3` und `Meta.builds/3` (lokale Datenbank, gecacht).

  - `item_comparison/2` – billig, bei jedem Poll
  - `cheat_sheet/5` – teurer, nur wenn sich Champion/Rolle/Gegner ändern
  - `find_player/2` – getrackter Spieler zur Riot-ID (lokal)
  """

  require Logger

  alias ElixirLolCode.{Matchups, Meta, StaticData}
  alias ElixirLolCode.LiveClient.Snapshot
  alias ElixirLolCode.LiveCompanion.{CheatSheet, Core, ItemComparison}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Ports.MatchStore
  alias ElixirLolCode.Profiles.Core, as: ProfilesCore

  @fallback_version "16.24.1"

  @doc "Lane-Gegner im Snapshot (siehe `Core.lane_opponent/2`)."
  defdelegate lane_opponent(snapshot, fallback), to: Core

  @doc "Rolle laut Client (siehe `Core.role/1`)."
  defdelegate role(snapshot), to: Core

  @doc "Fehlendes Gold bis zum empfohlenen Item (siehe `Core.missing_gold/2`)."
  defdelegate missing_gold(target_cost, gold), to: Core

  @doc "Ganzzahl mit Tausenderpunkt (siehe `Core.gold/1`)."
  defdelegate gold(n), to: Core

  @doc """
  Item-Vergleich mit dem Lane-Gegner (`fallback_opponent` = Champion-ID aus der Heuristik der
  Seite, falls der Client keine Rolle liefert). `nil` ohne Lane-Gegner.
  """
  @spec item_comparison(Snapshot.t() | nil, String.t() | nil) :: ItemComparison.t() | nil
  def item_comparison(%Snapshot{} = snapshot, fallback_opponent) do
    Core.item_comparison(snapshot, StaticData.items(version()), fallback_opponent)
  end

  def item_comparison(_snapshot, _fallback_opponent), do: nil

  @doc """
  Spickzettel für `champion` gegen `opponent` in `role`. Ohne `puuid` (Spieler nicht getrackt)
  fehlt die eigene Bilanz. Namen sind Anzeigenamen (optional).
  """
  @spec cheat_sheet(String.t() | nil, String.t(), String.t() | nil, String.t(), map()) ::
          CheatSheet.t()
  def cheat_sheet(puuid, champion, role, opponent, names \\ %{}) do
    {card, static} = card(puuid, champion, opponent)

    Core.cheat_sheet(%{
      champion: champion,
      opponent: opponent,
      champion_name: names[:champion],
      opponent_name: names[:opponent],
      role: role,
      meta_matchup: Meta.matchup(champion, role, opponent),
      meta_builds: Meta.builds(champion, role, opponent: opponent),
      card: card,
      items: static.items,
      runes: static.runes
    })
  end

  defp card(puuid, champion, opponent) when is_binary(puuid) do
    %{card: card, static: static} = Matchups.card(puuid, champion, opponent)
    {card, static}
  rescue
    exception ->
      Logger.warning("Live companion: matchup card failed: #{Exception.message(exception)}")
      {nil, static()}
  end

  defp card(_puuid, _champion, _opponent), do: {nil, static()}

  defp static do
    version = version()
    %{items: StaticData.items(version), runes: StaticData.runes(version)}
  end

  @doc "Getrackter Spieler zur Riot-ID (\"Name#TAG\") auf `platform` oder `nil` (nur lokal)."
  @spec find_player(String.t(), String.t()) :: TrackedPlayer.t() | nil
  def find_player(riot_id, platform) do
    case ProfilesCore.parse_riot_id(riot_id) do
      {:ok, {name, tag}} -> MatchStore.impl().find_tracked_player(name, tag, platform)
      _error -> nil
    end
  end

  defp version, do: Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)
end
