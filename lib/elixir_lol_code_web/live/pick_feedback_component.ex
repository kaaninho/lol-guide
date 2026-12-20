defmodule ElixirLolCodeWeb.PickFeedbackComponent do
  @moduledoc """
  „Wie gut ist der Picker?“ als eigenständige LiveComponent: lädt seine Daten selbst
  (`PickFeedback.report/1` bzw. `game_line/2`, nur lokal) per `assign_async` – die Eltern-
  LiveView braucht nur den Aufruf.

  - ohne `match_id`: Abschnitt für die Erkenntnisse (`id` = DOM-ID der Karte)
  - mit `match_id`: Zeile für die Spielauswertung (leer, wenn es keine Mitschrift gibt)
  """
  use ElixirLolCodeWeb, :live_component

  alias ElixirLolCode.PickFeedback
  alias ElixirLolCodeWeb.PickFeedbackComponents

  import ElixirLolCodeWeb.InsightsComponents, only: [section_card: 1]

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)
    socket = socket |> assign_new(:match_id, fn -> nil end) |> assign_new(:class, fn -> nil end)

    if Map.has_key?(socket.assigns, :feedback),
      do: {:ok, socket},
      else: {:ok, load(socket)}
  end

  defp load(%{assigns: %{puuid: puuid, match_id: nil}} = socket),
    do: assign_async(socket, :feedback, fn -> {:ok, %{feedback: PickFeedback.report(puuid)}} end)

  defp load(%{assigns: %{puuid: puuid, match_id: match_id}} = socket),
    do:
      assign_async(socket, :feedback, fn ->
        {:ok, %{feedback: PickFeedback.game_line(puuid, match_id)}}
      end)

  @impl true
  def render(%{match_id: nil} = assigns) do
    ~H"""
    <div class={@class}>
      <.section_card id={@id} title="Wie gut ist der Picker?">
        <:subtitle>
          Beim Lock in der Champion-Auswahl merkt sich RiftLedger die Vorschläge – nach dem Sync
          wird das Spiel zugeordnet. So siehst du, ob sich die Vorschläge lohnen.
        </:subtitle>
        <.async_result :let={report} assign={@feedback}>
          <:loading>
            <p class="text-sm text-slate-500">Lade Auswertung…</p>
          </:loading>
          <:failed>
            <p class="text-sm text-rose-400">Auswertung konnte nicht geladen werden.</p>
          </:failed>
          <PickFeedbackComponents.report report={report} />
        </.async_result>
      </.section_card>
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div id={@id}>
      <.async_result :let={line} assign={@feedback}>
        <PickFeedbackComponents.game_line :if={line} line={line} />
      </.async_result>
    </div>
    """
  end
end
