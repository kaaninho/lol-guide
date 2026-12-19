defmodule ElixirLolCodeWeb.LiveCompanionLoader do
  @moduledoc """
  Item-Vergleich und Matchup-Spickzettel für Live-Seite und Zweitbildschirm, als
  LiveView-Hooks (`attach/1` im `mount`, NACH `ItemAdvicePoller.attach/1` und VOR
  `EnemyTeamLoader.attach/1`, weil dieser `:live_snapshot_updated` anhält).

  Kein eigenes Polling: Auslöser ist `:live_snapshot_updated` vom `ItemAdvicePoller`; die
  Nachricht wird weitergereicht (`:cont`). Wer keinen weiteren Hook hat, muss sie in
  `handle_info/2` selbst ignorieren.

  - `:item_comparison` – `LiveCompanion.ItemComparison` oder `nil`; bei jedem Snapshot neu
    (nur Live-Client + gecachte Item-Daten).
  - `:cheat_sheet` – `:waiting` (kein Spiel) | `:no_opponent` | `:loading` |
    `{:ok, CheatSheet.t()}` | `{:error, reason}`; nur neu geladen, wenn sich eigener
    Champion, Rolle oder Lane-Gegner ändern (`:cheat_sheet_key`).

  PUUID aus `:live_puuid` oder dem Spectator-Spiel (`:game`); der Fallback-Lane-Gegner
  (Client ohne Rollen) ist der per Heuristik bestimmte Gegner des Spectator-Spiels.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, start_async: 3]

  alias ElixirLolCode.{LiveCompanion, Matchups}
  alias ElixirLolCode.LiveClient.Snapshot
  alias Phoenix.LiveView.AsyncResult

  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket) do
    socket
    |> assign(:item_comparison, nil)
    |> assign(:cheat_sheet, :waiting)
    |> assign(:cheat_sheet_key, nil)
    |> attach_hook(:live_companion_info, :handle_info, &handle_info/2)
    |> attach_hook(:live_companion_async, :handle_async, &handle_async/3)
  end

  defp handle_info(:live_snapshot_updated, socket), do: {:cont, refresh(socket)}
  defp handle_info(_message, socket), do: {:cont, socket}

  defp handle_async(:cheat_sheet, {:ok, {key, sheet}}, socket) do
    if socket.assigns.cheat_sheet_key == key,
      do: {:halt, assign(socket, :cheat_sheet, {:ok, sheet})},
      else: {:halt, socket}
  end

  defp handle_async(:cheat_sheet, {:exit, reason}, socket),
    do: {:halt, assign(socket, :cheat_sheet, {:error, {:exit, reason}})}

  defp handle_async(_name, _result, socket), do: {:cont, socket}

  defp refresh(socket) do
    snapshot = socket.assigns[:live_snapshot]
    fallback = fallback_opponent(socket.assigns)

    socket
    |> assign(:item_comparison, LiveCompanion.item_comparison(snapshot, fallback))
    |> load_sheet(snapshot, fallback)
  end

  defp load_sheet(socket, %Snapshot{me: %{champion_id: champion} = me} = snapshot, fallback)
       when is_binary(champion) do
    case LiveCompanion.lane_opponent(snapshot, fallback) do
      {%{champion_id: opponent} = player, _basis} when is_binary(opponent) ->
        role = LiveCompanion.role(snapshot)
        key = {champion, role, opponent}

        if socket.assigns.cheat_sheet_key == key do
          socket
        else
          puuid = puuid(socket.assigns)
          names = %{champion: me.champion_name, opponent: player.champion_name}

          socket
          |> assign(:cheat_sheet_key, key)
          |> assign(:cheat_sheet, :loading)
          |> start_async(:cheat_sheet, fn ->
            {key, LiveCompanion.cheat_sheet(puuid, champion, role, opponent, names)}
          end)
        end

      _none ->
        socket |> assign(:cheat_sheet_key, nil) |> assign(:cheat_sheet, :no_opponent)
    end
  end

  defp load_sheet(socket, _snapshot, _fallback),
    do: socket |> assign(:cheat_sheet_key, nil) |> assign(:cheat_sheet, :waiting)

  defp puuid(%{live_puuid: puuid}) when is_binary(puuid), do: puuid

  defp puuid(assigns) do
    case assigns[:game] do
      %AsyncResult{ok?: true, result: %{me: %{puuid: puuid}}} -> puuid
      _ -> nil
    end
  end

  defp fallback_opponent(assigns) do
    case assigns[:game] do
      %AsyncResult{ok?: true, result: %{me: %{}} = game} ->
        game |> Matchups.opponents() |> Matchups.default_opponent()

      _ ->
        nil
    end
  end
end
