defmodule ElixirLolCodeWeb.InsightsLive do
  @moduledoc "Erkenntnisse aus der gespeicherten Solo/Duo-Historie eines Beschwörers."
  use ElixirLolCodeWeb, :live_view

  import ElixirLolCodeWeb.InsightsComponents

  alias ElixirLolCode.{Champions, Insights}
  alias ElixirLolCodeWeb.SummonerPath
  alias Phoenix.LiveView.AsyncResult

  @impl true
  def mount(%{"platform" => platform, "riot_id" => slug}, _session, socket) do
    riot_id = SummonerPath.from_slug(slug)
    offset = utc_offset_minutes(socket)

    {:ok,
     socket
     |> assign(:page_title, "Erkenntnisse · #{riot_id}")
     |> assign(:riot_id, riot_id)
     |> assign(:platform, platform)
     |> assign(:profile_path, ~p"/summoners/#{platform}/#{slug}")
     |> assign(:lane_path, ~p"/summoners/#{platform}/#{slug}/lane")
     |> assign(:enemy, "")
     |> assign(:role, "")
     |> assign(:matchup_champion, "")
     |> assign(:suggestions, AsyncResult.ok([]))
     |> assign_async(:insights, fn -> load(riot_id, platform, offset) end)}
  end

  defp load(riot_id, platform, offset) do
    with {:ok, player} <- Insights.resolve_player(riot_id, platform) do
      {:ok,
       %{
         insights: %{
           player: player,
           report: Insights.report(player.puuid, utc_offset_minutes: offset),
           enemies: Insights.enemy_champions(player.puuid),
           champion_names: Champions.names()
         }
       }}
    end
  end

  defp utc_offset_minutes(socket) do
    with true <- connected?(socket),
         %{"timezone_offset" => offset} <- get_connect_params(socket),
         {:ok, minutes} <- to_minutes(offset) do
      minutes
    else
      _ -> 0
    end
  end

  defp to_minutes(value) when is_integer(value) and abs(value) <= 14 * 60, do: {:ok, value}

  defp to_minutes(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> to_minutes(int)
      _ -> :error
    end
  end

  defp to_minutes(_), do: :error

  @impl true
  def handle_event("pick", params, socket) do
    enemy = Map.get(params, "enemy", "")
    role = Map.get(params, "role", "")
    socket = assign(socket, enemy: enemy, role: role)

    case {enemy, socket.assigns.insights} do
      {"", _} ->
        {:noreply, assign(socket, :suggestions, AsyncResult.ok([]))}

      {_, %AsyncResult{ok?: true, result: %{player: %{puuid: puuid}}}} ->
        opts = if role == "", do: [], else: [team_position: role]

        {:noreply,
         assign_async(socket, :suggestions, fn ->
           {:ok, %{suggestions: Insights.pick_suggestions(puuid, enemy, opts)}}
         end)}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("filter_matchups", params, socket) do
    {:noreply, assign(socket, :matchup_champion, Map.get(params, "champion", ""))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="insights-page" class="space-y-6">
      <header class="flex flex-wrap items-end justify-between gap-3">
        <div class="min-w-0">
          <p class="text-sm text-slate-400">Erkenntnisse</p>
          <h1 class="truncate text-2xl font-bold text-slate-100 sm:text-3xl">
            {@riot_id}
            <span class="ml-1 rounded bg-slate-800 px-2 py-0.5 align-middle text-sm font-normal uppercase text-slate-400">
              {@platform}
            </span>
          </h1>
        </div>
        <div class="flex gap-2">
          <.link
            id="builds-link"
            navigate={@profile_path <> "/builds"}
            class="rounded-lg bg-slate-800 px-4 py-2 text-sm text-slate-100 hover:bg-slate-700"
          >
            Builds
          </.link>
          <.link
            id="insights-lane-link"
            navigate={@lane_path}
            class="rounded-lg bg-slate-800 px-4 py-2 text-sm text-slate-100 hover:bg-slate-700"
          >
            Lane-Phase
          </.link>
          <.link
            navigate={@profile_path}
            class="rounded-lg bg-slate-800 px-4 py-2 text-sm text-slate-100 hover:bg-slate-700"
          >
            Zum Profil
          </.link>
        </div>
      </header>

      <.async_result :let={data} assign={@insights}>
        <:loading>
          <div id="insights-loading" class="flex flex-col items-center gap-4 py-24 text-slate-400">
            <div class="h-10 w-10 animate-spin rounded-full border-4 border-slate-700 border-t-emerald-400" />
            <p>Erkenntnisse werden berechnet…</p>
          </div>
        </:loading>
        <:failed :let={failure}>
          <div
            id="insights-error"
            class="mx-auto mt-16 max-w-lg rounded-2xl border border-rose-900/60 bg-rose-950/40 p-8 text-center"
          >
            <h2 class="text-xl font-semibold text-rose-200">{error_title(failure)}</h2>
            <.link
              navigate={~p"/search"}
              class="mt-6 inline-block rounded-lg bg-slate-800 px-4 py-2 text-slate-100 hover:bg-slate-700"
            >
              Zur Suche
            </.link>
          </div>
        </:failed>

        <.empty_state :if={data.report.games == 0} profile_path={@profile_path} />

        <div :if={data.report.games > 0} id="insights" class="space-y-6">
          <div class="grid gap-6 lg:grid-cols-3">
            <.overview report={data.report} />

            <.section_card id="pick-helper" title="Pick-Helfer" class="lg:col-span-2">
              <:subtitle>
                Gegen wen spielst du in der Lane? Sortiert nach vorsichtiger Winrate.
              </:subtitle>
              <form id="pick-form" phx-change="pick" class="mb-4 flex flex-col gap-3 sm:flex-row">
                <label class="flex-1">
                  <span class="sr-only">Gegner-Champion</span>
                  <select
                    name="enemy"
                    class="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
                  >
                    <option value="">Gegner-Champion wählen…</option>
                    {Phoenix.HTML.Form.options_for_select(
                      Champions.select_options(data.champion_names, data.enemies),
                      @enemy
                    )}
                  </select>
                </label>
                <label>
                  <span class="sr-only">Rolle</span>
                  <select
                    name="role"
                    class="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-slate-100 focus:border-emerald-500 focus:ring-emerald-500 sm:w-44"
                  >
                    {Phoenix.HTML.Form.options_for_select(roles(), @role)}
                  </select>
                </label>
              </form>
              <.async_result :let={rows} assign={@suggestions}>
                <:loading>
                  <p class="text-sm text-slate-500">Lade Vorschläge…</p>
                </:loading>
                <:failed>
                  <p class="text-sm text-rose-400">Vorschläge konnten nicht geladen werden.</p>
                </:failed>
                <.pick_suggestions
                  rows={rows}
                  enemy={Champions.display_name(data.champion_names, @enemy)}
                />
              </.async_result>
            </.section_card>
          </div>

          <.section_card id="matchups" title="Matchups">
            <:subtitle>Eigener Champion gegen Lane-Gegner; Diffs @15 = du minus Gegner.</:subtitle>
            <form id="matchup-filter" phx-change="filter_matchups" class="mb-4">
              <label class="text-sm text-slate-400">
                Eigener Champion
                <select
                  name="champion"
                  class="ml-2 rounded-lg border border-slate-700 bg-slate-950 px-3 py-1.5 text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
                >
                  <option value="">Alle</option>
                  {Phoenix.HTML.Form.options_for_select(
                    Champions.select_options(
                      data.champion_names,
                      matchup_champions(data.report.matchups)
                    ),
                    @matchup_champion
                  )}
                </select>
              </label>
            </form>
            <.matchups rows={data.report.matchups} champion={@matchup_champion} />
          </.section_card>

          <.section_card id="champion-pool" title="Champion-Pool">
            <.champion_pool rows={data.report.champion_pool} />
          </.section_card>

          <.section_card id="lane-phase" title="Lane-Phase">
            <:subtitle>Nur Spiele mit Timeline-Daten; Werte = du minus Lane-Gegner.</:subtitle>
            <.lane_phase rows={data.report.lane_phase} />
          </.section_card>

          <.section_card id="synergies" title="Synergien & Duo-Partner">
            <.synergies synergies={data.report.synergies} duo_partners={data.report.duo_partners} />
          </.section_card>

          <div class="grid gap-6 lg:grid-cols-3">
            <.section_card id="game-length" title="Spiellänge">
              <.game_length rows={data.report.game_length} />
            </.section_card>

            <.section_card id="time-of-day" title="Tageszeit & Wochentag" class="lg:col-span-2">
              <:subtitle>
                Ortszeit deines Browsers. Balken = Winrate, Zahl darunter = Spiele; blasse Balken: wenige Spiele.
              </:subtitle>
              <.time_of_day hours={data.report.hours} weekdays={data.report.weekdays} />
            </.section_card>
          </div>

          <.section_card id="tilt" title="Tilt & Sessions">
            <:subtitle>
              Eine Session endet nach mehr als 30 Minuten Pause zwischen zwei Spielen.
            </:subtitle>
            <.tilt tilt={data.report.tilt} sessions={data.report.sessions} />
          </.section_card>

          <.section_card id="objectives" title="Objectives">
            <:subtitle>Durchschnitt pro Spiel (eigene Beteiligung).</:subtitle>
            <.objectives rows={data.report.objectives} />
          </.section_card>

          <.section_card id="trend" title="Trend pro Patch">
            <.trend rows={data.report.trend} />
          </.section_card>

          <p class="text-xs text-slate-500">
            * Vorsichtige Winrate: {confidence_help()}
          </p>
        </div>
      </.async_result>
    </div>
    """
  end

  defp error_title({:error, :not_found}), do: "Beschwörer nicht gefunden"
  defp error_title({:error, :rate_limited}), do: "Zu viele Anfragen – bitte kurz warten"
  defp error_title({:error, :invalid_riot_id}), do: "Ungültige Riot-ID"
  defp error_title({:error, :invalid_platform}), do: "Unbekannte Plattform"
  defp error_title(_), do: "Etwas ist schiefgelaufen"
end
