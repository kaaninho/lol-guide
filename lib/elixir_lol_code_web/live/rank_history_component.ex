defmodule ElixirLolCodeWeb.RankHistoryComponent do
  @moduledoc """
  Rangverlauf auf der Profilseite: lädt die Chart-Modelle über die Shell
  `ElixirLolCode.RankHistory` und schaltet zwischen Solo/Duo und Flex um.

  Die Eltern-LiveView kann mit `send_update(#{inspect(__MODULE__)}, id: ..., refresh: true)`
  neu laden lassen (z. B. nach einem Sync-Lauf).
  """
  use ElixirLolCodeWeb, :live_component

  alias ElixirLolCode.RankHistory
  alias ElixirLolCodeWeb.RankHistoryComponents

  @impl true
  def update(%{refresh: true}, socket), do: {:ok, load(socket)}

  def update(%{puuid: puuid, id: id}, socket) do
    {:ok, socket |> assign(id: id, puuid: puuid) |> load()}
  end

  defp load(socket) do
    charts = RankHistory.charts(socket.assigns.puuid)
    queue = Map.get(socket.assigns, :queue) || default_queue(charts)
    assign(socket, charts: charts, queue: queue)
  end

  # Solo/Duo, außer es gibt nur Flex-Daten.
  defp default_queue(%{solo_duo: %{points: []}, flex: %{points: [_ | _]}}), do: :flex
  defp default_queue(_charts), do: :solo_duo

  @impl true
  def handle_event("select_queue", %{"queue" => queue}, socket) do
    queue = Enum.find(Map.keys(socket.assigns.charts), :solo_duo, &(Atom.to_string(&1) == queue))
    {:noreply, assign(socket, :queue, queue)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <RankHistoryComponents.rank_history
        id={@id}
        chart={Map.fetch!(@charts, @queue)}
        queue={@queue}
        target={@myself}
      />
    </div>
    """
  end
end
