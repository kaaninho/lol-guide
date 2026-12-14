defmodule ElixirLolCodeWeb.EnemyTeamLoader do
  @moduledoc """
  Berechnet „Gegner-Team auf einen Blick“ für die Live-Spiel-Seite, als LiveView-Hooks
  (`attach/1` im `mount`, NACH `ItemAdvicePoller.attach/1`).

  Kein eigenes Polling: Auslöser ist `:live_snapshot_updated` vom `ItemAdvicePoller`
  (kommt nach jeder Live-Client-Abfrage, auch ohne Live-Client – dann ist
  `:live_snapshot` `nil`). Die Analyse (`EnemyTeam.analyze/2`) läuft per `start_async`.

  Setzt `:enemy_team` auf `%{game_id: id | nil, state: state}` mit `state`:
  `:waiting` | `{:ok, EnemyTeam.Report.t()}` | `{:error, reason}`.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, start_async: 3]

  alias ElixirLolCode.EnemyTeam
  alias Phoenix.LiveView.AsyncResult

  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket) do
    socket
    |> assign(:enemy_team, %{game_id: nil, state: :waiting})
    |> attach_hook(:enemy_team_info, :handle_info, &handle_info/2)
    |> attach_hook(:enemy_team_async, :handle_async, &handle_async/3)
  end

  defp handle_info(:live_snapshot_updated, socket) do
    case socket.assigns.game do
      %AsyncResult{ok?: true, result: %{me: %{}} = game} ->
        snapshot = socket.assigns[:live_snapshot]

        {:halt,
         start_async(socket, :enemy_team, fn ->
           {game.game_id, EnemyTeam.analyze(game, snapshot)}
         end)}

      _no_game ->
        {:halt, socket}
    end
  end

  defp handle_info(_message, socket), do: {:cont, socket}

  defp handle_async(:enemy_team, {:ok, {game_id, result}}, socket),
    do: {:halt, assign(socket, :enemy_team, %{game_id: game_id, state: result})}

  defp handle_async(:enemy_team, {:exit, reason}, socket) do
    game_id =
      case socket.assigns.game do
        %AsyncResult{ok?: true, result: %{game_id: id}} -> id
        _ -> nil
      end

    {:halt, assign(socket, :enemy_team, %{game_id: game_id, state: {:error, {:exit, reason}}})}
  end

  defp handle_async(_name, _result, socket), do: {:cont, socket}
end
