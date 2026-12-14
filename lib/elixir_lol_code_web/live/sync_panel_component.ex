defmodule ElixirLolCodeWeb.SyncPanelComponent do
  @moduledoc """
  Sync-Panel auf der Profilseite: gespeicherte Solo/Duo-Spiele, Live-Status und
  Fortschritt, manueller Sync, Backfill der Historie und Auto-Sync-Schalter.

  Spricht nur mit der Shell `ElixirLolCode.Sync`. Das PubSub-Abo läuft im Prozess der
  Eltern-LiveView (Komponenten teilen ihn); diese leitet `{:sync_status, status}` per
  `send_update(#{inspect(__MODULE__)}, id: ..., status: status)` weiter. Für die
  Kontingent-Anzeige schickt sie regelmäßig `refresh_budget: true`.
  """
  use ElixirLolCodeWeb, :live_component

  alias ElixirLolCode.Sync

  @impl true
  def mount(socket), do: {:ok, assign(socket, subscribed: false)}

  @impl true
  def update(%{status: status}, socket) do
    {:ok, socket |> assign(:status, status) |> assign_budget()}
  end

  def update(%{refresh_budget: true}, socket), do: {:ok, assign_budget(socket)}

  def update(%{puuid: puuid} = assigns, socket) do
    socket = assign(socket, :id, assigns.id)

    socket =
      if socket.assigns.subscribed or not connected?(socket) do
        socket
      else
        Sync.subscribe(puuid)
        assign(socket, :subscribed, true)
      end

    {:ok,
     socket |> assign(:puuid, puuid) |> assign(:status, Sync.status(puuid)) |> assign_budget()}
  end

  defp assign_budget(socket),
    do: assign(socket, :budget, Sync.request_budget(socket.assigns.puuid))

  @impl true
  def handle_event("sync_now", _params, socket) do
    {:noreply, request(socket, &Sync.sync_now/1)}
  end

  def handle_event("backfill", _params, socket) do
    {:noreply, request(socket, &Sync.start_backfill/1)}
  end

  def handle_event("toggle_auto_sync", _params, socket) do
    case Sync.set_auto_sync(socket.assigns.puuid, !socket.assigns.status.auto_sync) do
      {:ok, status} -> {:noreply, assign(socket, :status, status)}
      {:error, reason} -> {:noreply, assign_error(socket, reason)}
    end
  end

  defp request(socket, fun) do
    case fun.(socket.assigns.puuid) do
      :ok -> socket
      {:error, reason} -> assign_error(socket, reason)
    end
  end

  defp assign_error(socket, reason) do
    assign(socket, :status, %{socket.assigns.status | state: :error, error: reason})
  end

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:running, Sync.running?(assigns.status))
      |> assign(:percent, Sync.progress_percent(assigns.status))

    ~H"""
    <section id={@id} class="space-y-3 rounded-2xl border border-slate-800 bg-slate-900/70 p-4">
      <div class="flex items-center justify-between">
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">Match-Historie</h2>
        <span
          id={"#{@id}-state"}
          class={["rounded-full px-2 py-0.5 text-xs font-semibold", state_class(@status.state)]}
        >
          {state_label(@status.state)}
        </span>
      </div>

      <div>
        <p class="text-2xl font-semibold text-slate-100">
          <span id={"#{@id}-stored"}>{@status.stored_total}</span>
          <span :if={@status.target} class="text-sm font-normal text-slate-500">
            / {@status.target}
          </span>
        </p>
        <p class="text-xs text-slate-500">Gespeicherte Solo/Duo-Spiele</p>
      </div>

      <div :if={@percent} class="h-2 overflow-hidden rounded-full bg-slate-800">
        <div
          id={"#{@id}-progress"}
          class={[
            "h-full rounded-full transition-all",
            if(@status.backfill_done, do: "bg-emerald-500", else: "bg-sky-500")
          ]}
          style={"width: #{@percent}%"}
        />
      </div>

      <p id={"#{@id}-message"} class={["text-sm", message_class(@status)]}>
        {message(@status)}
      </p>

      <div class="flex flex-wrap gap-2">
        <button
          id={"#{@id}-sync-now"}
          type="button"
          phx-click="sync_now"
          phx-target={@myself}
          disabled={@running}
          class="rounded-lg bg-emerald-600 px-3 py-1.5 text-sm font-semibold text-white hover:bg-emerald-500 disabled:cursor-not-allowed disabled:opacity-50"
        >
          Jetzt synchronisieren
        </button>
        <button
          id={"#{@id}-backfill"}
          type="button"
          phx-click="backfill"
          phx-target={@myself}
          disabled={@running}
          class="rounded-lg bg-slate-800 px-3 py-1.5 text-sm font-semibold text-slate-100 hover:bg-slate-700 disabled:cursor-not-allowed disabled:opacity-50"
        >
          Historie laden (bis 1000)
        </button>
      </div>

      <.request_budget :if={@budget} id={"#{@id}-budget"} budget={@budget} />

      <button
        id={"#{@id}-auto-sync"}
        type="button"
        role="switch"
        aria-checked={to_string(@status.auto_sync)}
        phx-click="toggle_auto_sync"
        phx-target={@myself}
        class="flex w-full items-center justify-between gap-3 rounded-lg border border-slate-800 bg-slate-950/40 px-3 py-2 text-left"
      >
        <span>
          <span class="block text-sm text-slate-200">Automatisch synchronisieren</span>
          <span class="block text-xs text-slate-500">Neue Spiele regelmäßig im Hintergrund laden</span>
        </span>
        <span class={[
          "relative inline-flex h-5 w-9 shrink-0 rounded-full transition-colors",
          if(@status.auto_sync, do: "bg-emerald-500", else: "bg-slate-700")
        ]}>
          <span class={[
            "absolute top-0.5 h-4 w-4 rounded-full bg-white transition-all",
            if(@status.auto_sync, do: "left-4", else: "left-0.5")
          ]} />
        </span>
      </button>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :budget, :map, required: true

  defp request_budget(assigns) do
    assigns =
      assign(
        assigns,
        :percent,
        percent(assigns.budget.hour_remaining, assigns.budget.hour_capacity)
      )

    ~H"""
    <div id={@id} class="space-y-1.5 rounded-lg border border-slate-800 bg-slate-950/40 px-3 py-2">
      <div class="flex items-baseline justify-between gap-2">
        <span class="text-xs uppercase tracking-wider text-slate-500">
          Riot-Anfragen · {String.upcase(to_string(@budget.key))}
        </span>
        <span class="text-sm text-slate-200">
          ≈
          <span id={"#{@id}-remaining"} class="font-semibold">{thousands(@budget.hour_remaining)}</span>
          <span class="text-slate-500">/ {thousands(@budget.hour_capacity)} pro Stunde frei</span>
        </span>
      </div>
      <div class="h-1.5 overflow-hidden rounded-full bg-slate-800">
        <div class={["h-full rounded-full", budget_class(@percent)]} style={"width: #{@percent}%"} />
      </div>
      <p class="text-xs text-slate-500">
        In der letzten Stunde {thousands(@budget.hour_used)} genutzt · reicht für ≈ {thousands(
          sync_matches(@budget)
        )} Spiele (Sync nutzt max. {round(@budget.background_share * 100)} %)
      </p>
      <p class="text-xs text-slate-500">
        Gerade frei: {Enum.map_join(
          @budget.windows,
          " · ",
          &"#{&1.remaining}/#{&1.max} pro #{window_label(&1.window_ms)}"
        )}
      </p>
      <p :if={@budget.blocked_ms > 0} id={"#{@id}-blocked"} class="text-xs text-amber-300">
        Pause nach Rate-Limit: noch {div(@budget.blocked_ms + 999, 1000)} s
      </p>
    </div>
    """
  end

  defp percent(_part, 0), do: 0
  defp percent(part, total), do: round(part * 100 / total)

  defp budget_class(percent) when percent >= 50, do: "bg-emerald-500"
  defp budget_class(percent) when percent >= 20, do: "bg-amber-400"
  defp budget_class(_percent), do: "bg-rose-500"

  defp sync_matches(budget),
    do: Sync.matches_for_requests(floor(budget.hour_remaining * budget.background_share))

  defp window_label(ms) when rem(ms, 60_000) == 0, do: "#{div(ms, 60_000)} Min."
  defp window_label(ms) when ms <= 1_100, do: "Sek."
  defp window_label(ms) when ms <= 125_000 and ms > 115_000, do: "2 Min."
  defp window_label(ms), do: "#{Float.round(ms / 1000, 1)} s"

  defp thousands(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1.")
    |> String.reverse()
  end

  defp state_label(:idle), do: "Bereit"
  defp state_label(:syncing), do: "Synchronisiert…"
  defp state_label(:backfilling), do: "Lädt Historie…"
  defp state_label(:error), do: "Fehler"

  defp state_class(:idle), do: "bg-slate-800 text-slate-300"
  defp state_class(:error), do: "bg-rose-500/15 text-rose-300"
  defp state_class(_running), do: "bg-sky-500/15 text-sky-300"

  defp message_class(%{state: :error}), do: "text-rose-300"
  defp message_class(_status), do: "text-slate-400"

  defp message(%{state: :syncing, fetched: fetched}),
    do: "Suche neue Spiele… #{fetched} neu gespeichert."

  defp message(%{state: :backfilling, fetched: fetched}),
    do: "Lade ältere Spiele inkl. Timeline… #{fetched} neu gespeichert."

  defp message(%{state: :error, error: reason}), do: error_message(reason)
  defp message(%{backfill_done: true}), do: "Historie vollständig geladen."

  defp message(%{mode: mode, fetched: fetched}) when mode != nil,
    do: "Fertig – #{fetched} neue Spiele gespeichert."

  defp message(_status), do: "Neue Spiele werden automatisch beim Aufruf geladen."

  defp error_message(reason) when reason in [:unauthorized, :forbidden],
    do: "Riot-API-Key ungültig oder abgelaufen."

  defp error_message(:rate_limited),
    do: "Riot-Rate-Limit erreicht – bitte später erneut versuchen."

  defp error_message(:not_tracked), do: "Spieler wird noch nicht gespeichert."
  defp error_message(_reason), do: "Synchronisierung fehlgeschlagen. Bitte erneut versuchen."
end
