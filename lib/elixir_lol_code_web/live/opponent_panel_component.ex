defmodule ElixirLolCodeWeb.OpponentPanelComponent do
  @moduledoc """
  Gegner-Steckbriefe auf der Live-Spiel-Seite.

  Der wahrscheinliche Lane-Gegner wird beim ersten Rendern automatisch geladen, alle anderen
  Gegner erst auf Klick (jeder Steckbrief kostet bis zu 22 Riot-Anfragen). Jeder Steckbrief
  lädt asynchron über die Shell `ElixirLolCode.LiveGame.Opponent`; ein Fehler betrifft nur
  diesen Gegner. Geladene Steckbriefe bleiben bis zum Neuladen des Spiels erhalten.
  """
  use ElixirLolCodeWeb, :live_component

  alias ElixirLolCode.LiveGame.Opponent
  alias ElixirLolCodeWeb.OpponentComponents
  alias Phoenix.LiveView.AsyncResult

  @impl true
  def update(%{game: game} = assigns, socket) do
    socket = assign(socket, id: assigns.id, platform: assigns.platform, version: assigns.version)

    if socket.assigns[:game_id] == game.game_id do
      {:ok, socket}
    else
      enemies = for %{enemy: e} <- game.enemy_matchups, is_binary(e.puuid), not e.bot?, do: e
      lane = Enum.find_value(game.enemy_matchups, &(&1.likely_lane_opponent? && &1.enemy.puuid))

      socket =
        assign(socket,
          game_id: game.game_id,
          enemies: enemies,
          lane: lane,
          selected: lane,
          profiles: %{}
        )

      {:ok, if(lane, do: load(socket, lane), else: socket)}
    end
  end

  @impl true
  def handle_event("select_opponent", %{"puuid" => puuid}, socket) do
    if Enum.any?(socket.assigns.enemies, &(&1.puuid == puuid)) do
      socket = assign(socket, :selected, puuid)

      case socket.assigns.profiles[puuid] do
        %AsyncResult{ok?: true} -> {:noreply, socket}
        %AsyncResult{loading: loading} when loading != nil -> {:noreply, socket}
        _ -> {:noreply, load(socket, puuid)}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("retry_opponent", _params, socket) do
    case socket.assigns.selected do
      nil -> {:noreply, socket}
      puuid -> {:noreply, load(socket, puuid)}
    end
  end

  @impl true
  def handle_async({:opponent, puuid}, result, socket) do
    current = Map.get(socket.assigns.profiles, puuid, AsyncResult.loading())

    updated =
      case result do
        {:ok, {:ok, profile}} -> AsyncResult.ok(current, profile)
        {:ok, {:error, reason}} -> AsyncResult.failed(current, {:error, reason})
        {:exit, reason} -> AsyncResult.failed(current, {:exit, reason})
      end

    {:noreply, update(socket, :profiles, &Map.put(&1, puuid, updated))}
  end

  defp load(socket, puuid) do
    enemy = Enum.find(socket.assigns.enemies, &(&1.puuid == puuid))
    platform = socket.assigns.platform

    socket
    |> update(:profiles, &Map.put(&1, puuid, AsyncResult.loading()))
    |> start_async({:opponent, puuid}, fn -> Opponent.fetch(enemy, platform) end)
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        current: assigns.selected && assigns.profiles[assigns.selected],
        selected_enemy: Enum.find(assigns.enemies, &(&1.puuid == assigns.selected))
      )

    ~H"""
    <section id={@id} class="rounded-2xl border border-slate-800 bg-slate-900/70 p-5">
      <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
        Gegner-Steckbrief
      </h2>

      <p class="mt-1 text-xs text-slate-500">
        Rang, Erfahrung auf dem Champion und Form aus den letzten 20 Solo/Duo-Spielen.
        Der Lane-Gegner wird automatisch geladen, andere Gegner per Klick.
      </p>

      <div class="mt-4">
        <OpponentComponents.opponent_picker
          enemies={@enemies}
          selected={@selected}
          lane={@lane}
          version={@version}
          target={@myself}
        />
      </div>

      <div class="mt-4">
        <p :if={@selected == nil} id="opponent-empty" class="text-sm text-slate-400">
          Kein Lane-Gegner erkannt – wähle oben einen Gegner, um seinen Steckbrief zu laden.
        </p>

        <div
          :if={@current && @current.loading}
          id="opponent-loading"
          class="flex items-center gap-3 py-6 text-sm text-slate-400"
        >
          <div class="h-6 w-6 animate-spin rounded-full border-4 border-slate-700 border-t-emerald-400" />
          Lade Steckbrief von {@selected_enemy && @selected_enemy.champion_name}…
        </div>

        <div
          :if={@current && !@current.loading && @current.failed}
          id="opponent-error"
          class="rounded-xl border border-rose-900/60 bg-rose-950/40 p-4 text-sm"
        >
          <p class="font-semibold text-rose-200">Steckbrief nicht verfügbar</p>
          <p class="mt-1 text-slate-300">{error_message(@current.failed)}</p>
          <button
            id="opponent-retry"
            type="button"
            phx-click="retry_opponent"
            phx-target={@myself}
            class="mt-3 rounded-lg bg-slate-800 px-3 py-1 text-slate-100 hover:bg-slate-700"
          >
            Erneut versuchen
          </button>
        </div>

        <OpponentComponents.opponent_card
          :if={@current && !@current.loading && @current.ok?}
          profile={@current.result}
          version={@version}
        />
      </div>
    </section>
    """
  end

  defp error_message({:error, :rate_limited}),
    do: "Das Rate-Limit der Riot-API ist erreicht. Bitte kurz warten und erneut versuchen."

  defp error_message({:error, reason}) when reason in [:unauthorized, :forbidden],
    do: "Der Riot-API-Key ist ungültig oder abgelaufen."

  defp error_message({:error, :no_puuid}),
    do: "Für diesen Spieler liefert Riot keine Kennung."

  defp error_message(_failure),
    do: "Die Riot-API ist nicht erreichbar. Bitte später erneut versuchen."
end
