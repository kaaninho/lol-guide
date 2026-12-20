defmodule ElixirLolCodeWeb.ChampSelectState do
  @moduledoc """
  Gemeinsamer Champion-Auswahl-Zustand der LiveViews (Übersicht und `ChampSelectLive`).

  Assigns: `champ_select` (`nil` = noch nicht gefragt, sonst Ergebnis von
  `ChampSelect.session/0`), `champ_advice` (`ChampSelect.Advice` oder `nil`) und intern
  `champ_select_key`. Vorschläge werden nur neu berechnet, wenn sich Rolle, Picks, Hover
  oder Bans ändern (`ChampSelect.key/1`) – das Polling selbst fragt nur den lokalen Client.

  Beim eigenen Lock schreibt `PickFeedback.track/4` einmal die angezeigten Vorschläge mit
  (Assign `pick_tracker`, gespeichert in einem eigenen Prozess).

  Die nutzende LiveView leitet `handle_async(:champ_select, …)` und
  `handle_async(:champ_advice, …)` an `handle_async/4` weiter.
  """

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [start_async: 3]

  alias ElixirLolCode.{ChampSelect, PickFeedback}
  alias ElixirLolCode.ChampSelect.{Advice, Session}

  @doc "Startwerte der Assigns."
  @spec init(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def init(socket),
    do:
      assign(socket,
        champ_select: nil,
        champ_select_key: nil,
        champ_advice: nil,
        pick_tracker: PickFeedback.tracker()
      )

  @doc "Fragt die Session asynchron ab (lokaler League-Client)."
  @spec poll(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def poll(socket), do: start_async(socket, :champ_select, &ChampSelect.session/0)

  @doc "Die laufende Champion-Auswahl aus den Assigns oder `nil`."
  @spec session(map()) :: Session.t() | nil
  def session(%{champ_select: {:ok, %Session{} = session}}), do: session
  def session(_assigns), do: nil

  @doc "Ergebnisse von `:champ_select` und `:champ_advice` für den Spieler `puuid`."
  @spec handle_async(atom(), term(), Phoenix.LiveView.Socket.t(), String.t()) ::
          Phoenix.LiveView.Socket.t()
  def handle_async(:champ_select, {:ok, {:ok, %Session{} = session} = result}, socket, puuid) do
    key = ChampSelect.key(session)
    socket = assign(socket, champ_select: result)

    if key == socket.assigns.champ_select_key do
      track_pick(socket, puuid)
    else
      socket
      |> assign(champ_select_key: key, champ_advice: nil)
      |> start_async(:champ_advice, fn -> {key, ChampSelect.suggestions(puuid, session)} end)
      |> track_pick(puuid)
    end
  end

  def handle_async(:champ_select, {:ok, result}, socket, _puuid),
    do:
      assign(socket,
        champ_select: result,
        champ_select_key: nil,
        champ_advice: nil,
        pick_tracker: PickFeedback.tracker()
      )

  def handle_async(:champ_select, {:exit, reason}, socket, _puuid),
    do:
      assign(socket,
        champ_select: {:error, {:exit, reason}},
        champ_select_key: nil,
        champ_advice: nil,
        pick_tracker: PickFeedback.tracker()
      )

  def handle_async(:champ_advice, {:ok, {key, advice}}, socket, puuid) do
    if key == socket.assigns.champ_select_key,
      do: socket |> assign(champ_advice: advice) |> track_pick(puuid),
      else: socket
  end

  # Fehler beim Rechnen: leere Vorschläge statt ewig „wird berechnet“.
  def handle_async(:champ_advice, {:exit, _reason}, socket, _puuid),
    do: assign(socket, champ_advice: %Advice{})

  # Mitschrift beim eigenen Lock (genau einmal je Champion-Auswahl, siehe `PickFeedback`).
  defp track_pick(socket, puuid) do
    case session(socket.assigns) do
      nil ->
        socket

      session ->
        %{pick_tracker: tracker, champ_advice: advice} = socket.assigns
        assign(socket, pick_tracker: PickFeedback.track(tracker, session, advice, puuid))
    end
  end
end
