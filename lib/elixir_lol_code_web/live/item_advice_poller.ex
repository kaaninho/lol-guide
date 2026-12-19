defmodule ElixirLolCodeWeb.ItemAdvicePoller do
  @moduledoc """
  Polling der Live Client Data API für die Live-Spiel-Seite, als LiveView-Hooks
  (`attach/1` im `mount`), damit `LiveGameLive` nur einen Einhängepunkt braucht.

  Erwartet die Assigns `:riot_id` und `:game` (`AsyncResult` mit `LiveGame.Game`).
  Setzt `:item_advice` auf einen Zustand:

    * `:waiting` – noch nichts abgefragt / Spiel (Spectator) lädt noch
    * `:not_in_game` – auf diesem PC läuft kein Spiel
    * `{:other_player, riot_id | nil}` – am PC spielt jemand anderes
    * `{:ok, ItemAdvice.Advice.t()}` | `{:error, reason}`

  Außerdem `:live_snapshot`: der zuletzt gelesene `LiveClient.Snapshot`, wenn er zum
  gesuchten Spieler gehört, sonst `nil`. Nach jeder Abfrage geht `:live_snapshot_updated`
  an die LiveView (z. B. für `ElixirLolCodeWeb.EnemyTeamLoader`) – wer `attach/1` nutzt,
  muss diese Nachricht behandeln.

  Statt `:game` kann die LiveView `:live_puuid` (PUUID des Spielers) setzen – dann wird ohne
  Spectator-Spiel gepollt (Zweitbildschirm, `ElixirLolCodeWeb.LiveScreenLive`).

  Intervalle: #{3}s mit laufendem Spiel des Spielers am PC, sonst #{15}s (Option `slow_ms`);
  solange das Spectator-Spiel noch lädt, 1 s. Nur verbunden (kein Polling beim statischen Render).
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1, start_async: 3]

  alias ElixirLolCode.{ItemAdvice, LiveClient}
  alias Phoenix.LiveView.AsyncResult

  @poll :item_advice_poll
  @fast_ms 3_000
  @slow_ms 15_000
  @loading_ms 1_000

  @spec attach(Phoenix.LiveView.Socket.t(), keyword()) :: Phoenix.LiveView.Socket.t()
  def attach(socket, opts \\ []) do
    socket
    |> assign(:item_advice_slow_ms, Keyword.get(opts, :slow_ms, @slow_ms))
    |> assign(:item_advice, :waiting)
    |> assign(:item_advice_timer, nil)
    |> assign(:item_advice_prepared, false)
    |> assign(:live_snapshot, nil)
    |> attach_hook(:item_advice_info, :handle_info, &handle_info/2)
    |> attach_hook(:item_advice_async, :handle_async, &handle_async/3)
    |> then(&if(connected?(&1), do: schedule(&1, @loading_ms), else: &1))
  end

  defp handle_info(@poll, socket), do: {:halt, poll(socket)}
  defp handle_info(_message, socket), do: {:cont, socket}

  defp handle_async(:item_advice, result, socket) do
    {state, snapshot} =
      case result do
        {:ok, {state, snapshot}} -> {state, snapshot}
        {:exit, reason} -> {{:error, {:exit, reason}}, nil}
      end

    send(self(), :live_snapshot_updated)

    socket =
      socket
      |> assign(:item_advice, state)
      |> assign(:live_snapshot, snapshot)
      |> assign(:item_advice_prepared, socket.assigns.item_advice_prepared or ok?(state))
      |> schedule(if ok?(state), do: @fast_ms, else: socket.assigns.item_advice_slow_ms)

    {:halt, socket}
  end

  defp handle_async(_name, _result, socket), do: {:cont, socket}

  defp poll(socket) do
    socket = cancel_timer(socket)

    case puuid(socket.assigns) do
      {:ok, puuid} ->
        riot_id = socket.assigns.riot_id
        prepared? = socket.assigns.item_advice_prepared
        start_async(socket, :item_advice, fn -> fetch(riot_id, puuid, prepared?) end)

      :loading ->
        schedule(socket, @loading_ms)

      :none ->
        schedule(socket, socket.assigns.item_advice_slow_ms)
    end
  end

  defp puuid(%{live_puuid: puuid}) when is_binary(puuid), do: {:ok, puuid}

  defp puuid(assigns) do
    case assigns[:game] do
      %AsyncResult{ok?: true, result: %{me: %{puuid: puuid}}} when is_binary(puuid) ->
        {:ok, puuid}

      %AsyncResult{loading: loading} when loading != nil ->
        :loading

      _no_game ->
        :none
    end
  end

  defp fetch(riot_id, puuid, prepared?) do
    case LiveClient.snapshot() do
      {:ok, snapshot} ->
        if LiveClient.belongs_to?(snapshot, riot_id) do
          unless prepared?, do: ItemAdvice.prepare(puuid)
          {ItemAdvice.advise(puuid, snapshot), snapshot}
        else
          {{:other_player, snapshot.active_riot_id}, nil}
        end

      {:error, :not_in_game} ->
        {:not_in_game, nil}

      {:error, reason} ->
        {{:error, reason}, nil}
    end
  end

  defp ok?({:ok, _advice}), do: true
  defp ok?(_state), do: false

  defp schedule(socket, ms) do
    socket = cancel_timer(socket)
    assign(socket, :item_advice_timer, Process.send_after(self(), @poll, ms))
  end

  defp cancel_timer(%{assigns: %{item_advice_timer: ref}} = socket) when is_reference(ref) do
    Process.cancel_timer(ref)
    assign(socket, :item_advice_timer, nil)
  end

  defp cancel_timer(socket), do: socket
end
