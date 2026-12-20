defmodule ElixirLolCodeWeb.InsightsComponents do
  @moduledoc """
  Darstellung der Erkenntnisse (`Insights.Report` / `Insights.Row`).

  Reine Funktionskomponenten: bekommen fertige Rows/Reports und rechnen nichts
  Fachliches aus, nur Formatierung und Layout.
  """
  use Phoenix.Component

  alias ElixirLolCode.Insights.{Report, Row}
  alias ElixirLolCode.PickHelper.Result, as: PickResult
  alias ElixirLolCodeWeb.{DDragon, MetaComponents}

  @roles [
    {"Rolle automatisch", ""},
    {"Top", "TOP"},
    {"Jungle", "JUNGLE"},
    {"Mid", "MIDDLE"},
    {"Bot", "BOTTOM"},
    {"Support", "UTILITY"}
  ]

  @row_limit 10

  @periods [
    {"Gesamter Zeitraum", "all"},
    {"Letzte 30 Tage", "30d"},
    {"Aktueller Patch", "patch"}
  ]

  @tabs [
    {"overview", "Überblick"},
    {"matchups", "Matchups"},
    {"champions", "Champions"},
    {"pool", "Pool"},
    {"lane", "Lane"},
    {"deaths", "Tode"},
    {"team", "Team & Duo"},
    {"habits", "Gewohnheiten"},
    {"objectives", "Objectives"},
    {"patches", "Patches"}
  ]

  # Kurzfazit-Kacheln im Überblick: {Bereich, Titel, Reiter}.
  @summary_tiles [
    {:champion_pool, "Champion-Pool", "champions"},
    {:learning_curve, "Lernkurve", "champions"},
    {:pool, "Pool-Planer", "pool"},
    {:matchups, "Matchups", "matchups"},
    {:lane_phase, "Lane-Phase", "lane"},
    {:deaths, "Tode", "deaths"},
    {:team, "Team & Duo", "team"},
    {:tilt, "Tilt & Sessions", "habits"},
    {:time_of_day, "Tageszeit & Wochentag", "habits"},
    {:game_length, "Spiellänge", "habits"},
    {:objectives, "Objectives", "objectives"},
    {:trend, "Trend pro Patch", "patches"}
  ]

  @doc "Rollen für den Pick-Helfer als `{Label, team_position}`."
  def roles, do: @roles

  @doc "Reiter als `{Wert in der URL, Label}`; der erste ist der Standard."
  def tabs, do: @tabs

  # -- Seitenrahmen: Filter, Reiter, Kurzfazit ----------------------------------

  attr :params, :map, required: true, doc: "aktuelle Filter als URL-Query (String-Keys)"
  attr :champion_options, :list, required: true
  attr :min_games_options, :list, required: true

  @doc "Globale Filter (gelten für alle Reiter); Event `filter`."
  def filter_bar(assigns) do
    assigns = assign(assigns, roles: @roles, periods: @periods)

    ~H"""
    <form
      id="insights-filters"
      phx-change="filter"
      phx-submit="filter"
      class="flex flex-wrap items-end gap-3 rounded-2xl border border-slate-800 bg-slate-900/70 p-3"
    >
      <.filter_select label="Champion" name="champion">
        <option value="">Alle Champions</option>
        {Phoenix.HTML.Form.options_for_select(@champion_options, @params["champion"] || "")}
      </.filter_select>
      <.filter_select label="Rolle" name="role">
        {Phoenix.HTML.Form.options_for_select(@roles, @params["role"] || "")}
      </.filter_select>
      <.filter_select label="Zeitraum" name="period">
        {Phoenix.HTML.Form.options_for_select(@periods, @params["period"] || "all")}
      </.filter_select>
      <.filter_select label="Mind. Spiele" name="min">
        {Phoenix.HTML.Form.options_for_select(
          Enum.map(@min_games_options, &{Integer.to_string(&1), Integer.to_string(&1)}),
          @params["min"] || "3"
        )}
      </.filter_select>
      <label class="min-w-[10rem] flex-1 text-xs text-slate-400">
        Suche in Tabellen
        <input
          type="search"
          name="q"
          value={@params["q"] || ""}
          placeholder="Champion-Name…"
          phx-debounce="300"
          autocomplete="off"
          class="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-1.5 text-sm text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
        />
      </label>
    </form>
    """
  end

  attr :label, :string, required: true
  attr :name, :string, required: true
  slot :inner_block, required: true

  defp filter_select(assigns) do
    ~H"""
    <label class="text-xs text-slate-400">
      {@label}
      <select
        name={@name}
        class="mt-1 block rounded-lg border border-slate-700 bg-slate-950 px-3 py-1.5 text-sm text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
      >
        {render_slot(@inner_block)}
      </select>
    </label>
    """
  end

  attr :active, :string, required: true
  attr :path_fun, :any, required: true, doc: "Reiter-Wert → Pfad (mit aktuellen Filtern)"

  @doc "Reiterleiste; Links patchen die URL (`?tab=…`)."
  def tab_nav(assigns) do
    assigns = assign(assigns, :tabs, @tabs)

    ~H"""
    <nav id="insights-tabs" aria-label="Bereiche" class="-mx-4 overflow-x-auto px-4 sm:mx-0 sm:px-0">
      <ul class="flex min-w-max gap-1 border-b border-slate-800">
        <li :for={{value, label} <- @tabs}>
          <.link
            id={"tab-#{value}"}
            patch={@path_fun.(value)}
            aria-current={if value == @active, do: "page"}
            class={[
              "-mb-px inline-block border-b-2 px-3 py-2 text-sm font-medium",
              if(value == @active,
                do: "border-emerald-400 text-emerald-300",
                else: "border-transparent text-slate-400 hover:border-slate-600 hover:text-slate-200"
              )
            ]}
          >
            {label}
          </.link>
        </li>
      </ul>
    </nav>
    """
  end

  attr :summary, :map, required: true
  attr :path_fun, :any, required: true

  @doc "Kurzfazit-Kacheln aller Bereiche mit Link zum jeweiligen Reiter."
  def summary_tiles(assigns) do
    assigns = assign(assigns, :tiles, @summary_tiles)

    ~H"""
    <section id="summary-tiles">
      <h2 class="mb-3 text-sm font-semibold uppercase tracking-wider text-slate-400">Kurzfazit</h2>
      <div class="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
        <.link
          :for={{section, title, tab} <- @tiles}
          id={"summary-#{section}"}
          patch={@path_fun.(tab)}
          class="group rounded-2xl border border-slate-800 bg-slate-900/70 p-4 hover:border-slate-600"
        >
          <p class="flex items-center justify-between text-xs font-semibold uppercase tracking-wider text-slate-500">
            {title}
            <span class="font-normal normal-case text-emerald-400 group-hover:text-emerald-300">
              Details →
            </span>
          </p>
          <p class="mt-2 text-sm text-slate-300">
            <.summary_parts parts={@summary[section] || []} />
          </p>
        </.link>
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :summary, :list, default: nil, doc: "Kurzfazit-Teile `[%{tone, text}]` im Kopf"
  slot :subtitle
  slot :inner_block, required: true

  @doc """
  Einklappbarer Abschnitt (`<details>`), Kurzfazit im Kopf. Der Offen/zu-Zustand gehört dem
  Browser (`JS.ignore_attributes`), damit Server-Updates ihn nicht zurücksetzen.
  """
  def collapsible(assigns) do
    ~H"""
    <details
      id={@id}
      open
      phx-mounted={Phoenix.LiveView.JS.ignore_attributes("open")}
      class="group rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5"
    >
      <summary class="flex cursor-pointer list-none items-start gap-3">
        <span
          class="mt-0.5 text-slate-500 transition-transform group-open:rotate-90"
          aria-hidden="true"
        >
          ▶
        </span>
        <span class="min-w-0 flex-1">
          <span class="block text-sm font-semibold uppercase tracking-wider text-slate-400">
            {@title}
          </span>
          <span :if={@summary} id={"#{@id}-summary"} class="mt-1 block text-sm text-slate-300">
            <.summary_parts parts={@summary} />
          </span>
        </span>
      </summary>
      <p :if={@subtitle != []} class="mt-3 text-xs text-slate-500">{render_slot(@subtitle)}</p>
      <div class="mt-4">{render_slot(@inner_block)}</div>
    </details>
    """
  end

  attr :parts, :list, required: true, doc: "Teilaussagen `[%{tone, text}]`"

  @doc "Kurzfazit-Teile nebeneinander, jeder in seinem Ton, getrennt durch ein neutrales „·“."
  def summary_parts(assigns) do
    assigns = assign(assigns, :indexed, Enum.with_index(assigns.parts))

    ~H"""
    <span :for={{part, index} <- @indexed}>
      <span :if={index > 0} class="mx-1 text-slate-500" aria-hidden="true">·</span>
      <span data-tone={part.tone} class={tone_class(part.tone)}>{part.text}</span>
    </span>
    """
  end

  defp tone_class(:positive), do: "text-emerald-300"
  defp tone_class(:negative), do: "text-rose-300"
  defp tone_class(_), do: "text-slate-300"

  # -- Bausteine --------------------------------------------------------------

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :class, :any, default: nil
  slot :subtitle
  slot :inner_block, required: true

  @doc "Karte mit Überschrift für einen Abschnitt."
  def section_card(assigns) do
    ~H"""
    <section
      id={@id}
      class={["rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5", @class]}
    >
      <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">{@title}</h2>
      <p :if={@subtitle != []} class="mt-1 text-xs text-slate-500">{render_slot(@subtitle)}</p>
      <div class="mt-4">{render_slot(@inner_block)}</div>
    </section>
    """
  end

  @doc "Kleines Badge für Zeilen mit zu wenigen Spielen."
  def low_sample_badge(assigns) do
    ~H"""
    <span
      class="ml-1 whitespace-nowrap rounded-full bg-slate-800 px-1.5 py-0.5 text-[10px] font-medium text-slate-400"
      title="Zu wenige Spiele für eine belastbare Aussage"
    >
      wenige Spiele
    </span>
    """
  end

  attr :rows, :list, required: true
  attr :id, :string, required: true
  attr :label, :string, default: "Champion"
  attr :empty, :string, default: "Noch keine Daten."
  attr :limit, :integer, default: @row_limit, doc: "so viele Zeilen zunächst zeigen (nil = alle)"
  attr :expanded, :boolean, default: false, doc: "alle Zeilen zeigen"
  attr :hidden, :integer, default: 0, doc: "wegen Mindestanzahl Spiele ausgeblendete Zeilen"

  slot :col do
    attr :label, :string, required: true
  end

  @doc """
  Tabelle von Rows: Label, Spiele, S/N, Winrate, vorsichtige Winrate + zusätzliche Spalten.
  Zeilen mit `low_sample` werden abgeschwächt und markiert. Zeigt zunächst nur `limit` Zeilen
  und darunter einen Knopf „+N weitere anzeigen“ / „Weniger anzeigen“ (Event `toggle_rows`
  mit `table` = `id`).
  """
  def rows_table(assigns) do
    total = length(assigns.rows)
    limited? = assigns.limit != nil and total > assigns.limit

    assigns =
      assign(assigns,
        total: total,
        limited?: limited?,
        shown:
          if(limited? and not assigns.expanded,
            do: Enum.take(assigns.rows, assigns.limit),
            else: assigns.rows
          )
      )

    ~H"""
    <p :if={@rows == []} class="text-sm text-slate-500">{@empty}</p>
    <div :if={@rows != []} class="-mx-4 overflow-x-auto px-4 sm:mx-0 sm:px-0">
      <table id={@id} class="w-full min-w-[32rem] text-left text-sm">
        <thead class="text-xs uppercase tracking-wide text-slate-500">
          <tr class="border-b border-slate-800">
            <th class="py-2 pr-3 font-medium">{@label}</th>
            <th class="px-2 py-2 text-right font-medium">Spiele</th>
            <th class="px-2 py-2 text-right font-medium">S / N</th>
            <th class="px-2 py-2 text-right font-medium">Winrate</th>
            <th
              class="cursor-help px-2 py-2 text-right font-medium underline decoration-dotted"
              title={confidence_help()}
            >
              Vorsichtig
            </th>
            <th :for={col <- @col} class="px-2 py-2 text-right font-medium">{col.label}</th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={row <- @shown}
            class={["border-b border-slate-800/60 last:border-0", row.low_sample && "opacity-60"]}
            data-low-sample={to_string(row.low_sample)}
          >
            <td class="py-2 pr-3 text-slate-200">
              {row.label}<.low_sample_badge :if={row.low_sample} />
            </td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-300">{row.games}</td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-400">
              {row.wins} / {row.losses}
            </td>
            <td class={["px-2 py-2 text-right tabular-nums", win_rate_class(row.win_rate)]}>
              {pct(row.win_rate)}
            </td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-300">{pct(row.confidence)}</td>
            <td :for={col <- @col} class="px-2 py-2 text-right tabular-nums text-slate-300">
              {render_slot(col, row)}
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    <div
      :if={@limited? or @hidden > 0}
      class="mt-2 flex flex-wrap items-center justify-between gap-2 text-xs text-slate-500"
    >
      <button
        :if={@limited?}
        type="button"
        id={"#{@id}-toggle"}
        phx-click="toggle_rows"
        phx-value-table={@id}
        class="rounded-lg border border-slate-700 px-3 py-1 font-medium text-slate-300 hover:border-emerald-500 hover:text-emerald-300"
      >
        {if @expanded, do: "Weniger anzeigen", else: "+#{@total - @limit} weitere anzeigen"}
      </button>
      <p :if={@hidden > 0} id={"#{@id}-hidden"}>
        {@hidden} {if @hidden == 1, do: "Zeile", else: "Zeilen"} mit weniger Spielen ausgeblendet
      </p>
    </div>
    """
  end

  attr :rows, :list, required: true
  attr :id, :string, required: true
  attr :empty, :string, default: "Noch keine Daten."

  @doc """
  Einfaches Balkendiagramm (Tailwind-Divs): Winrate je Row, 50 %-Linie als Referenz.
  Spielanzahl steht unter jedem Balken; Tooltip mit allen Werten.
  """
  def win_rate_bars(assigns) do
    ~H"""
    <p :if={@rows == []} class="text-sm text-slate-500">{@empty}</p>
    <div :if={@rows != []} id={@id} class="overflow-x-auto">
      <div class="relative flex h-40 min-w-max items-end gap-0.5 border-b border-slate-700 pt-4">
        <div
          class="pointer-events-none absolute inset-x-0 border-t border-dashed border-slate-600"
          style="bottom: 50%"
          aria-hidden="true"
        >
          <span class="absolute -top-4 right-0 text-[10px] text-slate-500">50 %</span>
        </div>
        <div
          :for={row <- @rows}
          class="group relative flex h-full w-7 flex-col justify-end sm:w-8"
          title={bar_title(row)}
          data-key={to_string(row.key)}
        >
          <div
            class={[
              "rounded-t bg-emerald-400 transition-colors group-hover:bg-emerald-300",
              row.low_sample && "opacity-40"
            ]}
            style={"height: #{bar_height(row.win_rate)}%"}
          />
        </div>
      </div>
      <div class="flex min-w-max gap-0.5 pt-1">
        <div :for={row <- @rows} class="w-7 text-center sm:w-8">
          <p class="truncate text-[10px] text-slate-300">{row.label}</p>
          <p class="text-[10px] tabular-nums text-slate-500">{row.games}</p>
        </div>
      </div>
    </div>
    """
  end

  # -- Abschnitte ---------------------------------------------------------------

  attr :report, Report, required: true

  def overview(assigns) do
    assigns = assign(assigns, :top, top_champion(assigns.report))

    ~H"""
    <section
      id="overview"
      class="flex flex-wrap items-center gap-x-8 gap-y-3 rounded-2xl border border-slate-800 bg-slate-900/60 px-5 py-3"
    >
      <h2 class="text-xs font-semibold uppercase tracking-wide text-slate-500">
        Übersicht
        <span class="block font-normal normal-case tracking-normal">Ranked Solo/Duo, ohne Remakes</span>
      </h2>
      <.stat value={@report.games} label="Spiele" />
      <.stat value={"#{@report.wins}S #{@report.losses}N"} label="Bilanz" />
      <.stat value={pct(@report.win_rate)} label="Winrate" class={win_rate_class(@report.win_rate)} />
      <.stat :if={@top} value={@top.label} label={"meistgespielt · #{@top.games} Spiele"} />
      <span
        class="ml-auto cursor-help text-xs text-slate-500"
        title={"Vorsichtige Winrate: " <> confidence_help()}
      >
        ⓘ Vorsichtige Winrate
      </span>
    </section>
    """
  end

  attr :value, :any, required: true
  attr :label, :string, required: true
  attr :class, :string, default: "text-slate-100"

  defp stat(assigns) do
    ~H"""
    <div class="flex items-baseline gap-2">
      <span class={["text-xl font-semibold tabular-nums", @class]}>{@value}</span>
      <span class="text-xs text-slate-500">{@label}</span>
    </div>
    """
  end

  defp top_champion(%Report{champion_pool: pool}) when pool != [],
    do: Enum.max_by(pool, & &1.games)

  defp top_champion(_), do: nil

  attr :result, :any, default: nil, doc: "`PickHelper.Result` oder `nil` (kein Gegner gewählt)"
  attr :enemy, :string, default: nil, doc: "Anzeigename des Gegners"
  attr :names, :map, default: %{}
  attr :version, :string, required: true

  attr :card, :map,
    default: nil,
    doc:
      "`%{puuid, notes_path, games_path}` → Vorschläge klappen eine Matchup-Karte auf " <>
        "(`PickCardComponent`); `nil` = nur Liste"

  @doc """
  Ergebnis des Pick-Helfers: „Aus deinem Pool“ (kombinierter Score eigene Bilanz + Meta +
  Comfort) und „Starke Konter, die du (fast) nie spielst“ (Meta), je mit Begründung.
  """
  def pick_helper(%{result: nil} = assigns) do
    ~H"""
    <p class="text-sm text-slate-500">
      Wähle den Champion deines Lane-Gegners: Vorschläge aus deinem Pool (eigene Spiele gemischt mit der Meta aus Silber/Gold) und starke Konter, die du noch kaum spielst.
    </p>
    """
  end

  def pick_helper(%{result: %PickResult{role: nil}} = assigns) do
    ~H"""
    <p id="pick-empty" class="text-sm text-slate-500">
      Keine Rolle für {@enemy} bekannt – wähle eine Rolle.
    </p>
    """
  end

  def pick_helper(assigns) do
    ~H"""
    <div id="pick-result" class="space-y-4" data-role={@result.role}>
      <p class="text-xs text-slate-400">
        Rolle:
        <span class="font-semibold text-slate-200">{MetaComponents.role_label(@result.role)}</span>
        {role_source_text(@result.role_source, @enemy)}
      </p>
      <p
        :if={!@result.meta?}
        id="pick-no-meta"
        class="rounded-lg border border-amber-500/30 bg-amber-950/30 px-3 py-2 text-xs text-amber-200"
      >
        Keine Meta-Daten zu {@enemy} in dieser Rolle – die Werte stammen nur aus deinen eigenen Spielen.
      </p>

      <div>
        <h3 class="mb-2 text-xs font-semibold uppercase tracking-wide text-slate-500">
          Aus deinem Pool
        </h3>
        <p :if={@result.picks == []} id="pick-empty" class="text-sm text-slate-500">
          Keine eigenen Spiele in dieser Rolle gespeichert.
        </p>
        <ol :if={@result.picks != []} id="pick-suggestions" class="space-y-2">
          <li
            :for={{pick, index} <- Enum.with_index(@result.picks, 1)}
            data-champion={pick.champion}
            class="rounded-xl border border-slate-800 bg-slate-950/50 p-3"
          >
            <.pick_card
              card={@card}
              id={"pick-card-pool-#{pick.champion}"}
              champion={pick.champion}
              opponent={@result.opponent}
              role={@result.role}
              kind={:pick}
              names={@names}
            >
              <div class="flex items-center gap-3">
                <span class="w-6 text-lg font-bold tabular-nums text-slate-500">{index}.</span>
                <img
                  src={DDragon.champion_icon_url(@version, pick.champion)}
                  alt=""
                  class="h-9 w-9 shrink-0 rounded-lg bg-slate-800"
                />
                <div class="min-w-0 flex-1">
                  <div class="flex flex-wrap items-baseline justify-between gap-2">
                    <span class="font-semibold text-slate-100">{name(@names, pick.champion)}</span>
                    <span
                      class={[
                        "text-base font-semibold tabular-nums",
                        MetaComponents.win_rate_class(pick.score)
                      ]}
                      title={pick_title(pick)}
                    >
                      ≈ {round(pick.score)} %
                    </span>
                  </div>
                  <p class="text-xs text-slate-400">{pick_detail(pick)}</p>
                  <.reasons reasons={pick.reasons} />
                </div>
              </div>
            </.pick_card>
          </li>
        </ol>
      </div>

      <div :if={@result.meta?}>
        <h3 class="mb-2 text-xs font-semibold uppercase tracking-wide text-slate-500">
          Starke Konter, die du (fast) nie spielst
        </h3>
        <p :if={@result.counters == []} id="pick-no-counters" class="text-sm text-slate-500">
          Kein klarer Meta-Konter, den du noch nicht spielst.
        </p>
        <ol :if={@result.counters != []} id="pick-counters" class="space-y-2">
          <li
            :for={counter <- @result.counters}
            data-champion={counter.champion}
            class="rounded-xl border border-slate-800 bg-slate-950/50 p-3"
          >
            <.pick_card
              card={@card}
              id={"pick-card-counter-#{counter.champion}"}
              champion={counter.champion}
              opponent={@result.opponent}
              role={@result.role}
              kind={:counter}
              names={@names}
            >
              <div class="flex items-center gap-3">
                <img
                  src={DDragon.champion_icon_url(@version, counter.champion)}
                  alt=""
                  class="h-9 w-9 shrink-0 rounded-lg bg-slate-800"
                />
                <div class="min-w-0 flex-1 text-sm">
                  <span class="font-semibold text-slate-100">{name(@names, counter.champion)}</span>
                  <span class="text-slate-400">vs. {@enemy}</span>
                  <span class={[
                    "font-semibold tabular-nums",
                    MetaComponents.win_rate_class(counter.meta_win_rate)
                  ]}>
                    {round(counter.meta_win_rate)} %
                  </span>
                  <span class="text-slate-400">({counter.meta_games} Spiele)</span>
                  <span class="text-xs text-slate-500">– du: {own_games_text(counter.own_games)}</span>
                  <.reasons reasons={counter.reasons} />
                </div>
              </div>
            </.pick_card>
          </li>
        </ol>
      </div>
    </div>
    """
  end

  attr :reasons, :list, required: true

  defp reasons(assigns) do
    ~H"""
    <ul :if={@reasons != []} class="pick-reasons mt-1 space-y-0.5 text-xs text-slate-300">
      <li :for={reason <- @reasons}>{reason}</li>
    </ul>
    """
  end

  attr :card, :map, default: nil
  attr :id, :string, required: true
  attr :champion, :string, required: true
  attr :opponent, :string, required: true
  attr :role, :string, default: nil
  attr :kind, :atom, required: true
  attr :names, :map, default: %{}
  attr :version, :string, default: nil
  slot :inner_block, required: true

  # Ohne `card` nur die Zeile, sonst aufklappbar mit Matchup-Karte.
  defp pick_card(%{card: nil} = assigns), do: ~H"{render_slot(@inner_block)}"

  defp pick_card(assigns) do
    ~H"""
    <.live_component
      module={ElixirLolCodeWeb.PickCardComponent}
      id={@id}
      puuid={@card.puuid}
      champion={@champion}
      opponent={@opponent}
      role={@role}
      kind={@kind}
      names={@names}
      notes_path={@card.notes_path}
      games_path={@card.games_path}
    >
      {render_slot(@inner_block)}
    </.live_component>
    """
  end

  defp role_source_text(:meta, enemy), do: "(häufigste Meta-Rolle von #{enemy})"
  defp role_source_text(:matchups, enemy), do: "(deine häufigste Rolle gegen #{enemy})"
  defp role_source_text(:main_role, _enemy), do: "(deine Hauptrolle)"
  defp role_source_text(_source, _enemy), do: nil

  defp pick_detail(pick) do
    own =
      if pick.own_games > 0,
        do: "du #{pick.own_wins}/#{pick.own_games - pick.own_wins}",
        else: "du –"

    meta =
      if pick.meta_win_rate,
        do: "Meta #{round(pick.meta_win_rate)} % (#{pick.meta_games})",
        else: "Meta –"

    comfort =
      if pick.comfort != 0.0,
        do: " · Comfort #{signed(pick.comfort)} (#{pick.champion_games} Spiele)",
        else: ""

    "#{own} · #{meta}#{comfort}"
  end

  defp pick_title(pick) do
    "Gewicht: eigene Spiele #{round(pick.own_weight * 100)} % · Meta " <>
      "#{round(pick.meta_weight * 100)} %; Matchup #{pct(pick.matchup.value)}, " <>
      "Comfort #{signed(pick.comfort)} Punkte"
  end

  defp own_games_text(1), do: "1 Spiel"
  defp own_games_text(n), do: "#{n} Spiele"

  defp name(names, id), do: Map.get(names, id, id)

  attr :rows, :list, required: true
  attr :hidden, :integer, default: 0
  attr :expanded, :boolean, default: false
  attr :notes, :map, default: %{}, doc: "`%{{champion, opponent} => text}` eigener Notizen"
  attr :notes_path, :string, default: nil, doc: "Notizseite; `nil` = keine Notiz-Spalte"

  def matchups(assigns) do
    ~H"""
    <.rows_table
      id="matchups-table"
      rows={@rows}
      hidden={@hidden}
      expanded={@expanded}
      label="Matchup"
      empty="Keine Matchups mit Lane-Gegner gespeichert."
    >
      <:col :let={row} label="KDA">{num(row.metrics[:kda])}</:col>
      <:col :let={row} label="Gold@15">{signed(row.metrics[:avg_gold_diff_at_15])}</:col>
      <:col :let={row} label="CS@15">{signed(row.metrics[:avg_cs_diff_at_15])}</:col>
      <:col :let={row} :if={@notes_path} label="Notiz">
        <.matchup_note_link row={row} notes={@notes} notes_path={@notes_path} />
      </:col>
    </.rows_table>
    """
  end

  attr :row, :map, required: true
  attr :notes, :map, required: true
  attr :notes_path, :string, required: true

  # Icon mit Tooltip (Notiztext) bzw. „+“ → Notizseite mit vorausgewähltem Matchup.
  defp matchup_note_link(%{row: %{key: {champion, opponent}}} = assigns) do
    # Zeilen tragen die Riot-Schreibweise („FiddleSticks“), Notizen die Data-Dragon-ID.
    champion = ElixirLolCode.Champions.canonical_id(champion)
    opponent = ElixirLolCode.Champions.canonical_id(opponent)

    assigns =
      assign(assigns,
        text: Map.get(assigns.notes, {champion, opponent}),
        href:
          assigns.notes_path <> "?" <> URI.encode_query(champion: champion, opponent: opponent)
      )

    ~H"""
    <.link
      navigate={@href}
      class={[
        "matchup-note inline-flex",
        if(@text,
          do: "text-amber-300 hover:text-amber-200",
          else: "text-slate-600 hover:text-slate-300"
        )
      ]}
      title={@text || "Notiz anlegen"}
      data-has-note={to_string(@text != nil)}
    >
      <span class={[if(@text, do: "hero-document-text", else: "hero-plus"), "h-4 w-4"]} />
    </.link>
    """
  end

  defp matchup_note_link(assigns), do: ~H""

  attr :rows, :list, required: true
  attr :hidden, :integer, default: 0
  attr :expanded, :boolean, default: false

  def champion_pool(assigns) do
    ~H"""
    <.rows_table id="champion-pool-table" rows={@rows} hidden={@hidden} expanded={@expanded}>
      <:col :let={row} label="KDA">{num(row.metrics[:kda])}</:col>
      <:col :let={row} label="CS/min">{num(row.metrics[:cs_per_min])}</:col>
      <:col :let={row} label="KP">{pct(row.metrics[:kill_participation])}</:col>
      <:col :let={row} label="Schaden">{pct(row.metrics[:damage_share])}</:col>
      <:col :let={row} label="Sicht/min">{num(row.metrics[:vision_per_min])}</:col>
    </.rows_table>
    """
  end

  attr :rows, :list, required: true
  attr :hidden, :integer, default: 0
  attr :expanded, :boolean, default: false

  def lane_phase(assigns) do
    ~H"""
    <.rows_table
      id="lane-phase-table"
      rows={@rows}
      hidden={@hidden}
      expanded={@expanded}
      empty="Keine Spiele mit Timeline-Daten gespeichert."
    >
      <:col :let={row} label="Gold@10">{signed(row.metrics[:avg_gold_diff_at_10])}</:col>
      <:col :let={row} label="Gold@15">{signed(row.metrics[:avg_gold_diff_at_15])}</:col>
      <:col :let={row} label="CS@15">{signed(row.metrics[:avg_cs_diff_at_15])}</:col>
      <:col :let={row} label="XP@15">{signed(row.metrics[:avg_xp_diff_at_15])}</:col>
      <:col :let={row} label="Tode <15">{num(row.metrics[:avg_deaths_before_15])}</:col>
      <:col :let={row} label="Vorne @15">{pct(row.metrics[:lane_lead_rate])}</:col>
      <:col :let={row} label="WR vorne">{pct(row.metrics[:win_rate_when_ahead])}</:col>
      <:col :let={row} label="WR hinten">{pct(row.metrics[:win_rate_when_behind])}</:col>
    </.rows_table>
    """
  end

  attr :synergies, :list, required: true
  attr :duo_partners, :list, required: true
  attr :synergies_hidden, :integer, default: 0
  attr :duo_hidden, :integer, default: 0
  attr :expanded, :list, default: [], doc: "IDs der aufgeklappten Tabellen"

  def synergies(assigns) do
    ~H"""
    <div class="grid gap-6 lg:grid-cols-2">
      <div>
        <h3 class="mb-2 text-sm font-medium text-slate-300">Mit Champions im eigenen Team</h3>
        <.rows_table
          id="synergies-table"
          rows={@synergies}
          hidden={@synergies_hidden}
          expanded={"synergies-table" in @expanded}
          label="Mitspieler-Champion"
        />
      </div>
      <div>
        <h3 class="mb-2 text-sm font-medium text-slate-300">Duo-Partner</h3>
        <.rows_table
          id="duo-partners-table"
          rows={@duo_partners}
          hidden={@duo_hidden}
          expanded={"duo-partners-table" in @expanded}
          label="Spieler"
          empty="Keine wiederkehrenden Mitspieler gefunden."
        />
      </div>
    </div>
    """
  end

  attr :rows, :list, required: true

  def game_length(assigns) do
    ~H"""
    <.rows_table id="game-length-table" rows={@rows} label="Spiellänge">
      <:col :let={row} label="Ø Minuten">{num(row.metrics[:avg_minutes])}</:col>
    </.rows_table>
    """
  end

  attr :hours, :list, required: true
  attr :weekdays, :list, required: true

  def time_of_day(assigns) do
    ~H"""
    <div class="grid gap-6 lg:grid-cols-2">
      <div>
        <h3 class="mb-2 text-sm font-medium text-slate-300">Winrate nach Uhrzeit</h3>
        <.win_rate_bars id="hours-chart" rows={@hours} />
      </div>
      <div>
        <h3 class="mb-2 text-sm font-medium text-slate-300">Winrate nach Wochentag</h3>
        <.win_rate_bars id="weekdays-chart" rows={@weekdays} />
      </div>
    </div>
    """
  end

  attr :tilt, :list, required: true
  attr :sessions, :list, required: true

  def tilt(assigns) do
    ~H"""
    <div class="grid gap-6 lg:grid-cols-2">
      <div>
        <h3 class="mb-2 text-sm font-medium text-slate-300">Nach Niederlagen in Folge</h3>
        <.rows_table id="tilt-table" rows={@tilt} label="Serie davor" />
      </div>
      <div>
        <h3 class="mb-2 text-sm font-medium text-slate-300">
          Nach Spiel in der Session
          <span :if={session_count(@sessions)} class="font-normal text-slate-500">
            ({session_count(@sessions)} Sessions)
          </span>
        </h3>
        <.rows_table id="sessions-table" rows={@sessions} label="Spiel Nr." />
      </div>
    </div>
    """
  end

  attr :rows, :list, required: true
  attr :hidden, :integer, default: 0
  attr :expanded, :boolean, default: false

  def objectives(assigns) do
    ~H"""
    <.rows_table id="objectives-table" rows={@rows} hidden={@hidden} expanded={@expanded}>
      <:col :let={row} label="Drachen">{num(row.metrics[:avg_dragons])}</:col>
      <:col :let={row} label="Baron">{num(row.metrics[:avg_barons])}</:col>
      <:col :let={row} label="Herold">{num(row.metrics[:avg_heralds])}</:col>
      <:col :let={row} label="Türme">{num(row.metrics[:avg_turrets])}</:col>
      <:col :let={row} label="First Blood">{pct(row.metrics[:first_blood_rate])}</:col>
      <:col :let={row} label="Sicht/min">{num(row.metrics[:vision_per_min])}</:col>
      <:col :let={row} label="KP">{pct(row.metrics[:kill_participation])}</:col>
    </.rows_table>
    """
  end

  attr :rows, :list, required: true, doc: "chronologisch (für das Diagramm)"
  attr :table_rows, :list, default: nil, doc: "Zeilen der Tabelle (Default: `rows`)"
  attr :hidden, :integer, default: 0
  attr :expanded, :boolean, default: false

  def trend(assigns) do
    ~H"""
    <div class="space-y-4">
      <.win_rate_bars id="trend-chart" rows={@rows} />
      <.rows_table
        id="trend-table"
        rows={@table_rows || @rows}
        hidden={@hidden}
        expanded={@expanded}
        label="Patch"
      >
        <:col :let={row} label="KDA">{num(row.metrics[:kda])}</:col>
      </.rows_table>
    </div>
    """
  end

  attr :profile_path, :string, required: true

  @doc "Leerer Zustand: noch keine Spiele gespeichert."
  def empty_state(assigns) do
    ~H"""
    <div
      id="insights-empty"
      class="rounded-2xl border border-slate-800 bg-slate-900/70 p-8 text-center"
    >
      <h2 class="text-lg font-semibold text-slate-100">Noch keine Spiele gespeichert</h2>
      <p class="mt-2 text-slate-400">
        Für Erkenntnisse braucht es deine Ranked-Solo/Duo-Historie. Lade sie zuerst auf der Profilseite.
      </p>
      <.link
        navigate={@profile_path}
        class="mt-6 inline-block rounded-lg bg-emerald-500 px-4 py-2 font-semibold text-slate-950 hover:bg-emerald-400"
      >
        Zur Profilseite
      </.link>
    </div>
    """
  end

  # -- Formatierung --------------------------------------------------------------

  @doc false
  def confidence_help do
    "Untere Grenze des 95-%-Konfidenzintervalls (Wilson). Bei wenigen Spielen deutlich " <>
      "unter der Winrate – so landen Zufallstreffer nicht ganz oben."
  end

  defp session_count([%Row{metrics: %{sessions: n}} | _]) when is_integer(n), do: n
  defp session_count(_), do: nil

  defp bar_height(rate) when is_number(rate), do: rate |> max(0) |> min(100)
  defp bar_height(_), do: 0

  defp bar_title(row) do
    "#{row.label}: #{pct(row.win_rate)} Winrate, #{row.games} Spiele (#{row.wins}S #{row.losses}N), " <>
      "vorsichtig #{pct(row.confidence)}"
  end

  defp win_rate_class(rate) when is_number(rate) and rate >= 55, do: "text-emerald-400"
  defp win_rate_class(rate) when is_number(rate) and rate >= 45, do: "text-slate-100"
  defp win_rate_class(rate) when is_number(rate), do: "text-rose-400"
  defp win_rate_class(_), do: "text-slate-400"

  @doc false
  def pct(nil), do: "–"
  def pct(value) when is_number(value), do: "#{num(value)} %"

  @doc false
  def num(nil), do: "–"
  def num(value) when is_integer(value), do: Integer.to_string(value)

  def num(value) when is_float(value),
    do: :erlang.float_to_binary(value, decimals: 1) |> String.replace(".", ",")

  @doc false
  def signed(nil), do: "–"
  def signed(value) when is_number(value) and value > 0, do: "+" <> num(value)
  def signed(value) when is_number(value), do: num(value)
end
