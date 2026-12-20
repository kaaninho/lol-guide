defmodule ElixirLolCodeWeb.InsightsLive do
  @moduledoc """
  Erkenntnisse aus der gespeicherten Solo/Duo-Historie eines Beschwörers.

  Aufgeteilt in Reiter (`?tab=…`), mit globalen Filtern in der URL (`champion`, `role`,
  `period`, `min`, `q`). Die Spiele werden einmal geladen; Filterwechsel werten nur neu aus,
  wenn sich Champion/Rolle/Zeitraum ändern – Mindestspiele und Suche filtern nur Zeilen.
  """
  use ElixirLolCodeWeb, :live_view

  import ElixirLolCodeWeb.InsightsComponents
  import ElixirLolCodeWeb.LearningCurveComponents, only: [learning_curve: 1]
  import ElixirLolCodeWeb.PoolPlannerComponents, only: [pool_planner: 1]

  alias ElixirLolCode.{Champions, Deaths, Insights, Notes, PickHelper, PoolPlanner}
  alias ElixirLolCodeWeb.{BlindPickComponents, DDragon, DeathsComponents, SummonerPath}
  alias Phoenix.LiveView.AsyncResult

  @tab_values Enum.map(tabs(), &elem(&1, 0))
  @default_tab hd(@tab_values)

  # Für das Kurzfazit zählen nur Einträge mit mindestens so vielen Spielen.
  @summary_min_games 5

  @impl true
  def mount(%{"platform" => platform, "riot_id" => slug}, _session, socket) do
    riot_id = SummonerPath.from_slug(slug)

    {:ok,
     socket
     |> assign(:page_title, "Erkenntnisse · #{riot_id}")
     |> assign(:riot_id, riot_id)
     |> assign(:platform, platform)
     |> assign(:slug, slug)
     |> assign(:profile_path, ~p"/summoners/#{platform}/#{slug}")
     |> assign(:notes_path, ~p"/summoners/#{platform}/#{slug}/notes")
     |> assign(:games_path, ~p"/summoners/#{platform}/#{slug}" <> "/games")
     |> assign(:offset, utc_offset_minutes(socket))
     |> assign(:tab, @default_tab)
     |> assign(:filter, Insights.parse_filter(%{}))
     |> assign(:filter_params, %{})
     |> assign(:expanded, MapSet.new())
     |> assign(:games, nil)
     |> assign(:report_key, nil)
     |> assign(:report, nil)
     |> assign(:learning_curve, nil)
     |> assign(:summary, %{})
     |> assign(:tables, %{})
     |> assign(:enemy, "")
     |> assign(:role, "")
     |> assign(:suggestions, AsyncResult.ok(nil))
     |> assign(:blind, AsyncResult.ok(nil))
     |> assign(:version, DDragon.default_version())
     |> assign(:insights, AsyncResult.loading())
     |> assign(:deaths, AsyncResult.loading())
     |> assign(:death_key, nil)
     |> assign(:death_analysis, nil)
     |> assign(:pool_plan, AsyncResult.loading())
     |> assign(:pool_key, nil)
     |> start_async(:load, fn -> load(riot_id, platform) end)}
  end

  defp load(riot_id, platform) do
    with {:ok, player} <- Insights.resolve_player(riot_id, platform) do
      games = Insights.player_games(player.puuid)
      names = Champions.names()

      {:ok,
       %{
         player: player,
         games: games,
         # Gegner-Suche: häufigste eigene Lane-Gegner zuerst, dann alle Champions.
         enemy_ids: Champions.search_ids(names, Insights.frequent_enemies(games)),
         own_champions: Insights.own_champions(games),
         matchup_notes: Notes.matchup_index(player.puuid),
         champion_names: names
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
  def handle_params(params, _uri, socket) do
    tab = if params["tab"] in @tab_values, do: params["tab"], else: @default_tab
    filter = Insights.parse_filter(params)

    {:noreply,
     socket
     |> assign(tab: tab, filter: filter, filter_params: Insights.filter_params(filter))
     |> refresh()}
  end

  @impl true
  def handle_async(:load, {:ok, {:ok, data}}, socket) do
    {games, meta} = Map.pop(data, :games)
    puuid = meta.player.puuid

    {:noreply,
     socket
     |> assign(:games, games)
     |> assign(:insights, AsyncResult.ok(socket.assigns.insights, meta))
     |> start_async(:deaths, fn -> Deaths.load(puuid, games) end)
     |> load_blind()
     |> refresh()}
  end

  # Tode: beim ersten Aufruf aus den Timelines abgeleitet (dauert), danach aus dem DeathStore.
  def handle_async(:deaths, {:ok, {:ok, game_deaths}}, socket) do
    {:noreply, socket |> assign(:deaths, AsyncResult.ok(game_deaths)) |> refresh()}
  end

  def handle_async(:deaths, {:ok, {:error, _} = error}, socket) do
    {:noreply,
     socket |> assign(:deaths, AsyncResult.failed(socket.assigns.deaths, error)) |> refresh()}
  end

  def handle_async(:deaths, {:exit, reason}, socket) do
    {:noreply,
     socket
     |> assign(:deaths, AsyncResult.failed(socket.assigns.deaths, {:exit, reason}))
     |> refresh()}
  end

  def handle_async(:load, {:ok, {:error, _} = error}, socket) do
    {:noreply, assign(socket, :insights, AsyncResult.failed(socket.assigns.insights, error))}
  end

  def handle_async(:load, {:exit, reason}, socket) do
    {:noreply,
     assign(socket, :insights, AsyncResult.failed(socket.assigns.insights, {:exit, reason}))}
  end

  # Pool-Planer: neu nur bei geänderter Rolle (globaler Filter, sonst Hauptrolle).
  def handle_async(:pool_plan, {:ok, plan}, socket) do
    {:noreply, socket |> assign(:pool_plan, AsyncResult.ok(plan)) |> refresh()}
  end

  def handle_async(:pool_plan, {:exit, reason}, socket) do
    {:noreply,
     socket
     |> assign(:pool_plan, AsyncResult.failed(socket.assigns.pool_plan, {:exit, reason}))
     |> refresh()}
  end

  # Auswertung (nur bei geändertem Champion/Rolle/Zeitraum), Kurzfazit und sichtbare Zeilen.
  defp refresh(%{assigns: %{games: nil}} = socket), do: socket

  defp refresh(socket) do
    %{games: games, filter: filter, offset: offset} = socket.assigns
    key = Insights.filter_games_key(filter)

    socket =
      if socket.assigns.report_key == key do
        socket
      else
        assign(socket,
          report_key: key,
          report: Insights.report_for(games, filter, utc_offset_minutes: offset),
          learning_curve: Insights.learning_curve(games, filter)
        )
      end

    %{report: report, learning_curve: curve} = socket.assigns
    socket = socket |> refresh_deaths(key) |> refresh_pool(filter.role)

    assign(socket,
      summary:
        report
        |> Insights.summary(min_games: max(@summary_min_games, filter.min_games))
        |> Map.put(:learning_curve, Insights.learning_curve_summary(curve))
        |> Map.put(:deaths, death_summary(socket.assigns))
        |> Map.put(:pool, pool_summary(socket.assigns)),
      tables:
        report
        |> tables(filter)
        |> Map.put("learning-curve-list", visible_learning_curves(curve, filter))
    )
  end

  defp refresh_deaths(%{assigns: %{deaths: %AsyncResult{ok?: true}}} = socket, key) do
    if socket.assigns.death_key == key do
      socket
    else
      %{games: games, filter: filter, deaths: %{result: game_deaths}} = socket.assigns
      assign(socket, death_key: key, death_analysis: Deaths.analyze(games, game_deaths, filter))
    end
  end

  defp refresh_deaths(socket, _key), do: socket

  defp refresh_pool(%{assigns: %{pool_key: {:role, role}}} = socket, role), do: socket

  defp refresh_pool(socket, role) do
    games = socket.assigns.games

    socket
    |> assign(pool_key: {:role, role}, pool_plan: AsyncResult.loading())
    |> start_async(:pool_plan, fn -> PoolPlanner.for_games(games, role: role) end)
  end

  defp pool_summary(%{pool_plan: %AsyncResult{ok?: true, result: plan}} = assigns),
    do: PoolPlanner.summary(plan, champion_names(assigns))

  defp pool_summary(%{pool_plan: %AsyncResult{failed: failed}}) when failed not in [nil, false],
    do: [%{tone: :neutral, text: "Pool-Planer konnte nicht berechnet werden."}]

  defp pool_summary(_assigns), do: PoolPlanner.summary(nil, %{})

  defp champion_names(%{insights: %AsyncResult{ok?: true, result: data}}), do: data.champion_names
  defp champion_names(_assigns), do: %{}

  defp death_summary(%{deaths: %AsyncResult{ok?: true}, death_analysis: analysis}),
    do: analysis.summary

  defp death_summary(%{deaths: %AsyncResult{failed: failed}}) when failed not in [nil, false],
    do: [%{tone: :neutral, text: "Tode konnten nicht ausgewertet werden."}]

  defp death_summary(_assigns),
    do: [%{tone: :neutral, text: "Tode werden aus den Timelines ausgewertet …"}]

  defp tables(report, filter) do
    %{
      "matchups-table" => visible(report.matchups, filter),
      "champion-pool-table" => visible(report.champion_pool, filter),
      "lane-phase-table" => visible(report.lane_phase, filter),
      "synergies-table" => visible(report.synergies, filter),
      "duo-partners-table" => visible(report.duo_partners, filter, search: false),
      "objectives-table" => visible(report.objectives, filter, keep: [:all]),
      "trend-table" => visible(Enum.reverse(report.trend), filter, search: false)
    }
  end

  defp visible_learning_curves(curve, filter) do
    {champions, hidden} = Insights.visible_learning_curves(curve.champions, filter)
    %{rows: champions, hidden: hidden}
  end

  defp visible(rows, filter, opts \\ []) do
    {rows, hidden} = Insights.visible_rows(rows, filter, opts)
    %{rows: rows, hidden: hidden}
  end

  @impl true
  def handle_event("filter", params, socket) do
    filter_params = params |> Insights.parse_filter() |> Insights.filter_params()

    {:noreply,
     push_patch(socket, to: insights_path(socket.assigns, socket.assigns.tab, filter_params))}
  end

  def handle_event("toggle_rows", %{"table" => table}, socket) do
    expanded = socket.assigns.expanded

    expanded =
      if MapSet.member?(expanded, table),
        do: MapSet.delete(expanded, table),
        else: MapSet.put(expanded, table)

    {:noreply, assign(socket, :expanded, expanded)}
  end

  def handle_event("pick", params, socket) do
    pick(
      socket,
      Map.get(params, "enemy", socket.assigns.enemy),
      Map.get(params, "role", socket.assigns.role)
    )
  end

  # Auswahl aus der Gegner-Suche (`ChampionSearchComponent`).
  @impl true
  def handle_info({:champion_search, "pick-enemy", champion}, socket),
    do: pick(socket, champion || "", socket.assigns.role)

  defp pick(socket, enemy, role) do
    socket = assign(socket, enemy: enemy, role: role)

    case {enemy, socket.assigns.games} do
      {"", _} ->
        {:noreply, socket |> assign(:suggestions, AsyncResult.ok(nil)) |> load_blind()}

      {_, games} when is_list(games) ->
        {:noreply,
         assign_async(socket, :suggestions, fn ->
           {:ok, %{suggestions: PickHelper.for_games(games, enemy, role: role)}}
         end)}

      _ ->
        {:noreply, socket}
    end
  end

  # Sicherste Blind-Picks (ohne gewählten Gegner) für die gewählte Rolle, sonst die Hauptrolle.
  defp load_blind(%{assigns: %{games: games, role: role}} = socket) when is_list(games),
    do:
      assign_async(socket, :blind, fn -> {:ok, %{blind: PickHelper.blind(games, role: role)}} end)

  defp load_blind(socket), do: socket

  defp insights_path(assigns, tab, filter_params) do
    query = if tab == @default_tab, do: filter_params, else: Map.put(filter_params, "tab", tab)
    base = ~p"/summoners/#{assigns.platform}/#{assigns.slug}/insights"

    if query == %{}, do: base, else: base <> "?" <> URI.encode_query(query)
  end

  defp tab_path_fun(assigns), do: &insights_path(assigns, &1, assigns.filter_params)

  defp table(assigns, id), do: Map.get(assigns.tables, id, %{rows: [], hidden: 0})

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :path_fun, tab_path_fun(assigns))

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

        <.empty_state :if={data.own_champions == []} profile_path={@profile_path} />

        <div :if={data.own_champions != []} id="insights" class="space-y-4">
          <.filter_bar
            params={@filter_params}
            champion_options={Champions.select_options(data.champion_names, data.own_champions)}
            min_games_options={Insights.min_games_options()}
          />
          <.tab_nav active={@tab} path_fun={@path_fun} />

          <p
            :if={@report.games == 0}
            id="insights-no-games"
            class="rounded-2xl border border-slate-800 bg-slate-900/70 p-6 text-center text-slate-400"
          >
            Keine Spiele für diese Filter. Ändere Champion, Rolle oder Zeitraum.
          </p>

          <div :if={@report.games > 0} id={"tab-panel-#{@tab}"} class="space-y-4">
            <.tab_panel
              tab={@tab}
              data={data}
              report={@report}
              learning_curve={@learning_curve}
              summary={@summary}
              tables={@tables}
              expanded={@expanded}
              path_fun={@path_fun}
              enemy={@enemy}
              role={@role}
              suggestions={@suggestions}
              blind={@blind}
              version={@version}
              deaths={@deaths}
              death_analysis={@death_analysis}
              pool_plan={@pool_plan}
              notes_path={@notes_path}
              games_path={@games_path}
            />
          </div>

          <p class="text-xs text-slate-500">
            * Vorsichtige Winrate: {confidence_help()}
          </p>
        </div>
      </.async_result>
    </div>
    """
  end

  defp tab_panel(%{tab: "overview"} = assigns) do
    ~H"""
    <div class="grid gap-4 lg:grid-cols-3">
      <.overview report={@report} />

      <.section_card id="pick-helper" title="Pick-Helfer" class="lg:col-span-2">
        <:subtitle>
          Gegen wen spielst du in der Lane? Eigene Bilanz gemischt mit der Meta (Silber/Gold): wenige eigene Spiele → die Meta zählt mehr.
        </:subtitle>
        <div class="mb-4 flex flex-col gap-3 sm:flex-row">
          <%!-- Gegner: Suchfeld (alle Champions, eigene häufigste Gegner zuerst). --%>
          <div class="flex-1">
            <.live_component
              module={ElixirLolCodeWeb.ChampionSearchComponent}
              id="pick-enemy"
              label="Gegner-Champion"
              placeholder="Gegner-Champion suchen…"
              names={@data.champion_names}
              ids={@data.enemy_ids}
              selected={@enemy}
              version={@version}
            />
          </div>
          <form id="pick-form" phx-change="pick">
            <input type="hidden" name="enemy" value={@enemy} />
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
        </div>
        <.async_result :let={result} assign={@suggestions}>
          <:loading>
            <p class="text-sm text-slate-500">Lade Vorschläge…</p>
          </:loading>
          <:failed>
            <p class="text-sm text-rose-400">Vorschläge konnten nicht geladen werden.</p>
          </:failed>
          <.pick_helper
            result={result}
            enemy={Champions.display_name(@data.champion_names, @enemy)}
            names={@data.champion_names}
            version={@version}
            card={
              %{
                puuid: @data.player.puuid,
                notes_path: @notes_path,
                games_path: @games_path
              }
            }
          />
        </.async_result>
        <.async_result :let={blind} :if={@enemy == ""} assign={@blind}>
          <BlindPickComponents.safe_picks
            result={blind}
            names={@data.champion_names}
            version={@version}
          />
        </.async_result>
      </.section_card>

      <.live_component
        module={ElixirLolCodeWeb.PickFeedbackComponent}
        id="pick-feedback"
        puuid={@data.player.puuid}
        class="lg:col-span-3"
      />
    </div>

    <.summary_tiles summary={@summary} path_fun={@path_fun} />
    """
  end

  defp tab_panel(%{tab: "matchups"} = assigns) do
    assigns = assign(assigns, :t, table(assigns, "matchups-table"))

    ~H"""
    <.collapsible id="matchups" title="Matchups" summary={@summary.matchups}>
      <:subtitle>Eigener Champion gegen Lane-Gegner; Diffs @15 = du minus Gegner.</:subtitle>
      <.matchups
        rows={@t.rows}
        hidden={@t.hidden}
        expanded={"matchups-table" in @expanded}
        notes={@data.matchup_notes}
        notes_path={@notes_path}
      />
    </.collapsible>
    """
  end

  defp tab_panel(%{tab: "champions"} = assigns) do
    assigns =
      assign(assigns,
        t: table(assigns, "champion-pool-table"),
        lc: table(assigns, "learning-curve-list")
      )

    ~H"""
    <.collapsible id="champion-pool" title="Champion-Pool" summary={@summary.champion_pool}>
      <.champion_pool
        rows={@t.rows}
        hidden={@t.hidden}
        expanded={"champion-pool-table" in @expanded}
      />
    </.collapsible>

    <.collapsible id="learning-curve" title="Lernkurve" summary={@summary.learning_curve}>
      <:subtitle>
        n-tes Spiel auf einem Champion, gezählt ab dem ersten gespeicherten Solo/Duo-Spiel; die
        Filter wählen nur aus, welche Spiele eingehen. Aufklappen für Diagramm und Stufen.
      </:subtitle>
      <.learning_curve
        curve={@learning_curve}
        champions={@lc.rows}
        hidden={@lc.hidden}
        expanded={"learning-curve-list" in @expanded}
      />
    </.collapsible>
    """
  end

  defp tab_panel(%{tab: "lane"} = assigns) do
    assigns = assign(assigns, :t, table(assigns, "lane-phase-table"))

    ~H"""
    <.collapsible id="lane-phase" title="Lane-Phase" summary={@summary.lane_phase}>
      <:subtitle>Nur Spiele mit Timeline-Daten; Werte = du minus Lane-Gegner.</:subtitle>
      <.lane_phase rows={@t.rows} hidden={@t.hidden} expanded={"lane-phase-table" in @expanded} />
    </.collapsible>
    """
  end

  defp tab_panel(%{tab: "team"} = assigns) do
    assigns =
      assign(assigns,
        syn: table(assigns, "synergies-table"),
        duo: table(assigns, "duo-partners-table")
      )

    ~H"""
    <.collapsible id="synergies" title="Synergien & Duo-Partner" summary={@summary.team}>
      <.synergies
        synergies={@syn.rows}
        synergies_hidden={@syn.hidden}
        duo_partners={@duo.rows}
        duo_hidden={@duo.hidden}
        expanded={MapSet.to_list(@expanded)}
      />
    </.collapsible>
    """
  end

  defp tab_panel(%{tab: "habits"} = assigns) do
    ~H"""
    <.collapsible id="tilt" title="Tilt & Sessions" summary={@summary.tilt}>
      <:subtitle>
        Eine Session endet nach mehr als 30 Minuten Pause zwischen zwei Spielen.
      </:subtitle>
      <.tilt tilt={@report.tilt} sessions={@report.sessions} />
    </.collapsible>

    <.collapsible id="time-of-day" title="Tageszeit & Wochentag" summary={@summary.time_of_day}>
      <:subtitle>
        Ortszeit deines Browsers. Balken = Winrate, Zahl darunter = Spiele; blasse Balken: wenige Spiele.
      </:subtitle>
      <.time_of_day hours={@report.hours} weekdays={@report.weekdays} />
    </.collapsible>

    <.collapsible id="game-length" title="Spiellänge" summary={@summary.game_length}>
      <.game_length rows={@report.game_length} />
    </.collapsible>
    """
  end

  defp tab_panel(%{tab: "objectives"} = assigns) do
    assigns = assign(assigns, :t, table(assigns, "objectives-table"))

    ~H"""
    <.collapsible id="objectives" title="Objectives" summary={@summary.objectives}>
      <:subtitle>Durchschnitt pro Spiel (eigene Beteiligung).</:subtitle>
      <.objectives rows={@t.rows} hidden={@t.hidden} expanded={"objectives-table" in @expanded} />
    </.collapsible>
    """
  end

  defp tab_panel(%{tab: "patches"} = assigns) do
    assigns = assign(assigns, :t, table(assigns, "trend-table"))

    ~H"""
    <.collapsible id="trend" title="Trend pro Patch" summary={@summary.trend}>
      <:subtitle>Diagramm chronologisch, Tabelle mit dem neuesten Patch zuerst.</:subtitle>
      <.trend
        rows={@report.trend}
        table_rows={@t.rows}
        hidden={@t.hidden}
        expanded={"trend-table" in @expanded}
      />
    </.collapsible>
    """
  end

  defp tab_panel(%{tab: "pool"} = assigns) do
    ~H"""
    <.async_result :let={plan} assign={@pool_plan}>
      <:loading>
        <p id="pool-loading" class="py-10 text-center text-slate-400">
          Pool-Planer rechnet Kombinationen …
        </p>
      </:loading>
      <:failed>
        <p id="pool-error" class="py-10 text-center text-rose-300">
          Pool-Planer konnte nicht berechnet werden.
        </p>
      </:failed>
      <.pool_planner plan={plan} names={@data.champion_names} version={@version} />
    </.async_result>
    """
  end

  defp tab_panel(%{tab: "deaths"} = assigns) do
    ~H"""
    <.async_result assign={@deaths}>
      <:loading>
        <p id="deaths-loading" class="py-10 text-center text-slate-400">
          Tode werden aus den gespeicherten Timelines ausgewertet … (beim ersten Mal etwas länger)
        </p>
      </:loading>
      <:failed>
        <p id="deaths-error" class="py-10 text-center text-rose-300">
          Tode konnten nicht ausgewertet werden.
        </p>
      </:failed>
      <DeathsComponents.deaths_tab analysis={@death_analysis} />
    </.async_result>
    """
  end

  defp error_title({:error, :not_found}), do: "Beschwörer nicht gefunden"
  defp error_title({:error, :rate_limited}), do: "Zu viele Anfragen – bitte kurz warten"
  defp error_title({:error, :invalid_riot_id}), do: "Ungültige Riot-ID"
  defp error_title({:error, :invalid_platform}), do: "Unbekannte Plattform"
  defp error_title(_), do: "Etwas ist schiefgelaufen"
end
