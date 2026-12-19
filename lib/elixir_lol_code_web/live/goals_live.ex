defmodule ElixirLolCodeWeb.GoalsLive do
  @moduledoc """
  Trainingsziele (`/summoners/:platform/:riot_id/goals`): Ziele anlegen, bearbeiten,
  archivieren und je Ziel den Fortschritt (✓/✗-Leiste der letzten 20 Spiele, Quote, Serie,
  Trend, Verlauf) – alles über `ElixirLolCode.Goals`, ohne Riot-Anfrage.

  Nur getrackte Spieler (gespeicherte Spiele). Nach jedem abgeschlossenen Sync (PubSub)
  wird neu ausgewertet.
  """
  use ElixirLolCodeWeb, :live_view

  alias ElixirLolCode.{Goals, Sync}
  alias ElixirLolCodeWeb.{GoalsComponents, SummonerPath}
  alias Phoenix.LiveView.AsyncResult

  @empty_params %{
    "kind" => "",
    "target" => "",
    "champion_name" => "",
    "role" => "",
    "retroactive" => "true"
  }

  @impl true
  def mount(%{"platform" => platform, "riot_id" => slug}, _session, socket) do
    riot_id = SummonerPath.from_slug(slug)

    socket =
      socket
      |> assign(:page_title, "Ziele · #{riot_id}")
      |> assign(:riot_id, riot_id)
      |> assign(:profile_path, ~p"/summoners/#{platform}/#{slug}")
      |> assign(:params, @empty_params)
      |> assign(:errors, %{})
      |> assign(:editing, nil)
      |> assign(:edit_params, %{})
      |> assign(:edit_errors, %{})

    case Goals.find_player(riot_id, platform) do
      {:ok, player} ->
        if connected?(socket), do: :ok = Sync.subscribe(player.puuid)
        {:ok, socket |> assign(:player, player) |> load()}

      {:error, reason} ->
        {:ok,
         socket
         |> assign(:player, nil)
         |> assign(:overview, AsyncResult.failed(AsyncResult.loading(), {:error, reason}))}
    end
  end

  defp load(socket) do
    puuid = socket.assigns.player.puuid
    assign_async(socket, :overview, fn -> {:ok, %{overview: Goals.overview(puuid)}} end)
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  @impl true
  def handle_event("validate", params, socket) do
    {:noreply, assign(socket, :params, form_params(params))}
  end

  def handle_event("create", params, socket) do
    params = form_params(params)

    case Goals.create(socket.assigns.player.puuid, params) do
      {:ok, goal} ->
        {:noreply,
         socket
         |> assign(:params, @empty_params)
         |> assign(:errors, %{})
         |> put_flash(:info, "Ziel „#{Goals.describe(goal)}“ angelegt.")
         |> load()}

      {:error, errors} when is_map(errors) ->
        {:noreply, socket |> assign(:params, params) |> assign(:errors, errors)}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Ziel konnte nicht gespeichert werden.")}
    end
  end

  def handle_event("edit", %{"id" => id}, socket) do
    with %{ok?: true, result: overview} <- socket.assigns.overview,
         id = String.to_integer(id),
         %{goal: goal} <- Enum.find(overview.active, &(&1.goal.id == id)) do
      {:noreply,
       socket
       |> assign(:editing, id)
       |> assign(:edit_errors, %{})
       |> assign(:edit_params, %{
         "target" => Goals.format_target(goal),
         "champion_name" => goal.champion_name || "",
         "role" => goal.role || "",
         "retroactive" => to_string(goal.retroactive)
       })}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("cancel_edit", _params, socket),
    do: {:noreply, assign(socket, editing: nil, edit_errors: %{})}

  def handle_event("update", params, socket) do
    params = form_params(params)

    case Goals.update(socket.assigns.player.puuid, socket.assigns.editing, params) do
      {:ok, _goal} ->
        {:noreply,
         socket
         |> assign(editing: nil, edit_errors: %{})
         |> put_flash(:info, "Ziel gespeichert.")
         |> load()}

      {:error, errors} when is_map(errors) ->
        {:noreply, assign(socket, edit_params: params, edit_errors: errors)}

      {:error, :not_found} ->
        {:noreply, socket |> assign(:editing, nil) |> load()}
    end
  end

  def handle_event(action, %{"id" => id}, socket) when action in ~w(archive restore delete) do
    puuid = socket.assigns.player.puuid
    id = String.to_integer(id)

    result =
      case action do
        "archive" -> Goals.archive(puuid, id)
        "restore" -> Goals.restore(puuid, id)
        "delete" -> Goals.delete(puuid, id)
      end

    message =
      case {action, result} do
        {_, {:error, _}} -> nil
        {"archive", _} -> "Ziel archiviert."
        {"restore", _} -> "Ziel wieder aktiv."
        {"delete", _} -> "Ziel gelöscht."
      end

    socket = if message, do: put_flash(socket, :info, message), else: socket
    {:noreply, socket |> assign(:editing, nil) |> load()}
  end

  @impl true
  def handle_info({:sync_status, %{state: state}}, socket) when state in [:idle, :error],
    do: {:noreply, load(socket)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp form_params(params), do: Map.take(params, Map.keys(@empty_params))

  # ---------------------------------------------------------------------------
  # Render
  # ---------------------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <div id="goals" class="space-y-4">
      <div class="flex flex-wrap items-baseline justify-between gap-2">
        <h1 class="text-2xl font-bold text-slate-100">Trainingsziele</h1>
        <.link navigate={@profile_path} class="text-sm text-emerald-400 hover:text-emerald-300">
          ← Spiele von {@riot_id}
        </.link>
      </div>

      <.async_result :let={overview} assign={@overview}>
        <:loading>
          <p id="goals-loading" class="py-16 text-center text-slate-400">Ziele werden geladen …</p>
        </:loading>
        <:failed :let={failure}>
          <div
            id="goals-error"
            class="mx-auto mt-10 max-w-lg rounded-2xl border border-slate-800 bg-slate-900/70 p-6 text-center"
          >
            <h2 class="text-lg font-semibold text-slate-100">{error_title(failure)}</h2>
            <p class="mt-2 text-sm text-slate-400">{error_text(failure)}</p>
          </div>
        </:failed>

        <section class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4">
          <h2 class="mb-3 text-sm font-semibold uppercase tracking-wider text-slate-400">
            Neues Ziel
          </h2>
          <GoalsComponents.goal_form
            id="goal-form"
            params={@params}
            errors={@errors}
            champions={overview.champions}
            submit="create"
            change="validate"
          />
        </section>

        <p :if={overview.active == []} id="goals-empty" class="text-sm text-slate-400">
          Noch keine aktiven Ziele. Jedes neue Solo/Duo-Spiel wird automatisch gegen deine Ziele geprüft.
        </p>

        <div id="goals-active" class="space-y-3">
          <GoalsComponents.progress_card
            :for={progress <- overview.active}
            progress={progress}
            names={overview.names}
          >
            <:actions>
              <button
                :if={@editing != progress.goal.id}
                type="button"
                phx-click="edit"
                phx-value-id={progress.goal.id}
                class="text-emerald-400 hover:text-emerald-300"
              >
                Bearbeiten
              </button>
              <button
                type="button"
                phx-click="archive"
                phx-value-id={progress.goal.id}
                class="text-slate-400 hover:text-slate-200"
              >
                Archivieren
              </button>
            </:actions>
            <div :if={@editing == progress.goal.id} class="mt-3 border-t border-slate-800 pt-3">
              <GoalsComponents.goal_form
                id={"goal-edit-#{progress.goal.id}"}
                params={@edit_params}
                errors={@edit_errors}
                champions={overview.champions}
                submit="update"
                kind_fixed={progress.goal.kind}
                submit_label="Speichern"
              >
                <:actions>
                  <button
                    type="button"
                    phx-click="cancel_edit"
                    class="rounded-lg border border-slate-700 px-3 py-1.5 text-sm text-slate-200 hover:border-emerald-500"
                  >
                    Abbrechen
                  </button>
                </:actions>
              </GoalsComponents.goal_form>
            </div>
          </GoalsComponents.progress_card>
        </div>

        <details
          :if={overview.archived != []}
          id="goals-archived"
          class="rounded-2xl border border-slate-800 bg-slate-900/40 p-4"
        >
          <summary class="cursor-pointer text-sm font-semibold text-slate-300">
            Archiviert ({length(overview.archived)})
          </summary>
          <ul class="mt-3 divide-y divide-slate-800 text-sm">
            <li
              :for={goal <- overview.archived}
              id={"archived-goal-#{goal.id}"}
              class="flex flex-wrap items-center gap-3 py-2"
            >
              <span class="flex-1 text-slate-300">
                {Goals.describe(goal)}
                <span class="text-xs text-slate-500">
                  {Goals.restriction(goal, overview.names)}
                </span>
              </span>
              <button
                type="button"
                phx-click="restore"
                phx-value-id={goal.id}
                class="text-emerald-400 hover:text-emerald-300"
              >
                Wieder aktivieren
              </button>
              <button
                type="button"
                phx-click="delete"
                phx-value-id={goal.id}
                data-confirm="Ziel endgültig löschen?"
                class="text-rose-400 hover:text-rose-300"
              >
                Löschen
              </button>
            </li>
          </ul>
        </details>
      </.async_result>
    </div>
    """
  end

  defp error_title({:error, :not_tracked}), do: "Spieler nicht gespeichert"
  defp error_title({:error, :invalid_riot_id}), do: "Ungültige Riot-ID"
  defp error_title(_failure), do: "Konnte nicht geladen werden"

  defp error_text({:error, :not_tracked}),
    do: "Öffne zuerst das Profil – danach werden die Solo/Duo-Spiele gespeichert und geprüft."

  defp error_text({:error, :invalid_riot_id}), do: "Eine Riot-ID sieht so aus: Name#TAG."
  defp error_text(_failure), do: "Bitte später erneut versuchen."
end
