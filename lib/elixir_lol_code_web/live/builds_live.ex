defmodule ElixirLolCodeWeb.BuildsLive do
  @moduledoc """
  Build-Analyse eines Beschwörers: Item-Kerne, Runen, Beschwörerzauber und
  Skill-Reihenfolgen pro eigenem Champion, optional gegen einen Lane-Gegner.
  Fehlende Builds werden beim ersten Aufruf asynchron aufbereitet.
  """
  use ElixirLolCodeWeb, :live_view

  import ElixirLolCodeWeb.InsightsComponents,
    only: [section_card: 1, pct: 1, confidence_help: 0]

  import ElixirLolCodeWeb.BuildsComponents
  import ElixirLolCodeWeb.MetaComponents, only: [role_label: 1]

  alias ElixirLolCode.{Builds, Champions, Insights}
  alias ElixirLolCodeWeb.{DDragon, SummonerPath}
  alias Phoenix.LiveView.AsyncResult

  @impl true
  def mount(%{"platform" => platform, "riot_id" => slug}, _session, socket) do
    riot_id = SummonerPath.from_slug(slug)

    {:ok,
     socket
     |> assign(:page_title, "Builds · #{riot_id}")
     |> assign(:riot_id, riot_id)
     |> assign(:platform, platform)
     |> assign(:profile_path, ~p"/summoners/#{platform}/#{slug}")
     |> assign(:insights_path, ~p"/summoners/#{platform}/#{slug}/insights")
     |> assign(:champion, "")
     |> assign(:opponent, "")
     |> assign_async([:data, :analysis], fn -> load(riot_id, platform) end)}
  end

  defp load(riot_id, platform) do
    with {:ok, player} <- Insights.resolve_player(riot_id, platform),
         {:ok, _derived} <- Builds.derive_missing(player.puuid) do
      champions = Builds.champions(player.puuid)

      analysis =
        case champions do
          [{champion, _games} | _] -> analyze(player.puuid, champion, "")
          [] -> nil
        end

      {:ok,
       %{
         data: %{player: player, champions: champions, champion_names: Champions.names()},
         analysis: analysis
       }}
    end
  end

  defp analyze(puuid, champion, opponent) do
    puuid
    |> Builds.analysis(champion, opponent: opponent)
    |> Map.put(:opponents, Builds.opponents(puuid, champion))
  end

  @impl true
  def handle_event("select", params, socket) do
    case socket.assigns.data do
      %AsyncResult{ok?: true, result: %{player: %{puuid: puuid}}} ->
        current = current_champion(socket.assigns)
        champion = Map.get(params, "champion", current)
        opponent = if champion == current, do: Map.get(params, "opponent", ""), else: ""

        {:noreply,
         socket
         |> assign(champion: champion, opponent: opponent)
         |> assign_async(:analysis, fn ->
           {:ok, %{analysis: analyze(puuid, champion, opponent)}}
         end)}

      _ ->
        {:noreply, socket}
    end
  end

  defp current_champion(%{champion: "", analysis: %AsyncResult{result: %{analysis: analysis}}}),
    do: analysis.champion

  defp current_champion(%{champion: champion}), do: champion

  @impl true
  def render(assigns) do
    ~H"""
    <div id="builds-page" class="space-y-6">
      <header class="flex flex-wrap items-end justify-between gap-3">
        <div class="min-w-0">
          <p class="text-sm text-slate-400">Builds</p>
          <h1 class="truncate text-2xl font-bold text-slate-100 sm:text-3xl">
            {@riot_id}
            <span class="ml-1 rounded bg-slate-800 px-2 py-0.5 align-middle text-sm font-normal uppercase text-slate-400">
              {@platform}
            </span>
          </h1>
        </div>
        <div class="flex gap-2">
          <.link
            navigate={@insights_path}
            class="rounded-lg bg-slate-800 px-4 py-2 text-sm text-slate-100 hover:bg-slate-700"
          >
            Erkenntnisse
          </.link>
          <.link
            navigate={@profile_path}
            class="rounded-lg bg-slate-800 px-4 py-2 text-sm text-slate-100 hover:bg-slate-700"
          >
            Zum Profil
          </.link>
        </div>
      </header>

      <.async_result :let={data} assign={@data}>
        <:loading>
          <div id="builds-loading" class="flex flex-col items-center gap-4 py-24 text-slate-400">
            <div class="h-10 w-10 animate-spin rounded-full border-4 border-slate-700 border-t-emerald-400" />
            <p>Builds werden aufbereitet…</p>
            <p class="text-xs text-slate-500">
              Beim ersten Aufruf werden alle gespeicherten Spiele ausgewertet – das kann etwas dauern.
            </p>
          </div>
        </:loading>
        <:failed :let={failure}>
          <div
            id="builds-error"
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

        <div
          :if={data.champions == []}
          id="builds-empty"
          class="mx-auto mt-12 max-w-lg rounded-2xl border border-slate-800 bg-slate-900/70 p-8 text-center"
        >
          <h2 class="text-lg font-semibold text-slate-100">Noch keine Builds</h2>
          <p class="mt-2 text-sm text-slate-400">
            Es sind noch keine Solo/Duo-Spiele gespeichert. Synchronisiere zuerst deine Spiele im Profil.
          </p>
          <.link
            navigate={@profile_path}
            class="mt-6 inline-block rounded-lg bg-emerald-600 px-4 py-2 text-sm font-medium text-white hover:bg-emerald-500"
          >
            Zum Profil
          </.link>
        </div>

        <div :if={data.champions != []} id="builds" class="space-y-6">
          <.async_result :let={result} assign={@analysis}>
            <:loading>
              <p id="analysis-loading" class="text-sm text-slate-500">Lade Builds…</p>
            </:loading>
            <:failed>
              <p class="text-sm text-rose-400">Builds konnten nicht geladen werden.</p>
            </:failed>

            <form
              id="build-filter"
              phx-change="select"
              class="flex flex-col gap-3 rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:flex-row sm:items-end"
            >
              <img
                src={DDragon.champion_icon_url(result.static.version, result.analysis.champion)}
                alt=""
                class="hidden h-12 w-12 rounded-lg border border-slate-700 sm:block"
              />
              <label class="flex-1 text-sm text-slate-400">
                Eigener Champion
                <select
                  name="champion"
                  class="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
                >
                  {Phoenix.HTML.Form.options_for_select(
                    options(data.champion_names, data.champions),
                    result.analysis.champion
                  )}
                </select>
              </label>
              <label class="flex-1 text-sm text-slate-400">
                Gegen (Lane-Gegner)
                <select
                  name="opponent"
                  class="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
                >
                  <option value="">Alle Gegner</option>
                  {Phoenix.HTML.Form.options_for_select(
                    options(data.champion_names, result.opponents),
                    result.analysis.opponent || ""
                  )}
                </select>
              </label>
            </form>

            <p id="builds-summary" class="text-sm text-slate-400">
              {result.analysis.games} Spiele ({result.analysis.wins} S / {result.analysis.losses} N, {pct(
                result.analysis.win_rate
              )} Winrate), davon {result.analysis.timeline_games} mit Timeline-Daten (Basis für Items und Skills).
            </p>

            <p :if={result.meta} id="builds-meta-note" class="text-xs text-sky-300/80">
              Spalte „Meta“ und blaue Kästen: dieselbe Wahl in Silber/Gold-Spielen
              (Winrate · Anteil), Rolle {role_label(result.meta.role)}.
            </p>

            <div class="grid gap-6 lg:grid-cols-2">
              <.section_card id="item-cores" title="Item-Kerne" class="lg:col-span-2">
                <:subtitle>Die ersten drei fertigen Items in Kaufreihenfolge.</:subtitle>
                <.build_table
                  id="item-cores-table"
                  rows={result.analysis.item_cores}
                  kind={:item_core}
                  static={result.static}
                  label="Kern"
                  empty="Noch keine Spiele mit drei fertigen Items."
                  meta={result.meta && result.meta.item_cores}
                />
                <.meta_list
                  id="item-cores-meta"
                  meta={result.meta && result.meta.item_cores}
                  kind={:item_core}
                  static={result.static}
                  opponent={opponent_name(data.champion_names, result.analysis.opponent)}
                />
              </.section_card>

              <.section_card id="first-items" title="Erstes Item">
                <.build_table
                  id="first-items-table"
                  rows={result.analysis.first_items}
                  kind={:item}
                  static={result.static}
                  label="Item"
                  meta={result.meta && result.meta.first_items}
                />
                <.meta_list
                  id="first-items-meta"
                  meta={result.meta && result.meta.first_items}
                  kind={:item}
                  static={result.static}
                  opponent={opponent_name(data.champion_names, result.analysis.opponent)}
                />
              </.section_card>

              <.section_card id="keystones" title="Keystones">
                <.build_table
                  id="keystones-table"
                  rows={result.analysis.keystones}
                  kind={:keystone}
                  static={result.static}
                  label="Keystone"
                  meta={result.meta && result.meta.keystones}
                />
                <.meta_list
                  id="keystones-meta"
                  meta={result.meta && result.meta.keystones}
                  kind={:keystone}
                  static={result.static}
                  opponent={opponent_name(data.champion_names, result.analysis.opponent)}
                />
              </.section_card>

              <.section_card id="rune-trees" title="Runenbäume">
                <.build_table
                  id="rune-trees-table"
                  rows={result.analysis.rune_trees}
                  kind={:rune_tree}
                  static={result.static}
                  label="Primär + Sekundär"
                />
              </.section_card>

              <.section_card id="summoner-spells" title="Beschwörerzauber">
                <.build_table
                  id="summoner-spells-table"
                  rows={result.analysis.summoner_spells}
                  kind={:spells}
                  static={result.static}
                  label="Zauber"
                  meta={result.meta && result.meta.summoner_spells}
                />
                <.meta_list
                  id="summoner-spells-meta"
                  meta={result.meta && result.meta.summoner_spells}
                  kind={:spells}
                  static={result.static}
                  opponent={opponent_name(data.champion_names, result.analysis.opponent)}
                />
              </.section_card>

              <.section_card id="skill-orders" title="Skill-Reihenfolge" class="lg:col-span-2">
                <:subtitle>Reihenfolge, in der Q, W und E maximiert werden.</:subtitle>
                <.build_table
                  id="skill-orders-table"
                  rows={result.analysis.skill_orders}
                  kind={:skills}
                  static={result.static}
                  label="Max-Reihenfolge"
                  meta={result.meta && result.meta.skill_orders}
                />
                <.meta_list
                  id="skill-orders-meta"
                  meta={result.meta && result.meta.skill_orders}
                  kind={:skills}
                  static={result.static}
                  opponent={opponent_name(data.champion_names, result.analysis.opponent)}
                />
              </.section_card>
            </div>
          </.async_result>

          <p class="text-xs text-slate-500">* Vorsichtige Winrate: {confidence_help()}</p>
        </div>
      </.async_result>
    </div>
    """
  end

  defp opponent_name(_names, nil), do: nil
  defp opponent_name(names, id), do: Champions.display_name(names, id)

  defp options(names, counted) do
    for {id, games} <- counted, do: {"#{Champions.display_name(names, id)} (#{games})", id}
  end

  defp error_title({:error, :not_found}), do: "Beschwörer nicht gefunden"
  defp error_title({:error, :rate_limited}), do: "Zu viele Anfragen – bitte kurz warten"
  defp error_title({:error, :invalid_riot_id}), do: "Ungültige Riot-ID"
  defp error_title({:error, :invalid_platform}), do: "Unbekannte Plattform"
  defp error_title(_), do: "Etwas ist schiefgelaufen"
end
