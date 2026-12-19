defmodule ElixirLolCodeWeb.DashboardComponents do
  @moduledoc """
  Kacheln der Übersichtsseite (`ElixirLolCodeWeb.DashboardLive`): Live-Game, Deine Form,
  Deine Champions im Patch, Daten & Crawler, dazu das Suchformular der Leerseite.

  Reine Funktionskomponenten. Die Crawler-Buttons senden `crawl_pause`/`crawl_resume`
  (wie `MetaCrawlComponents.crawl_status/1`), das Suchformular `search`.
  """
  use ElixirLolCodeWeb, :html

  alias ElixirLolCode.Dashboard
  alias ElixirLolCode.Dashboard.Live
  alias ElixirLolCode.MetaCrawl.Status, as: CrawlStatus
  alias ElixirLolCode.RankHistory.Chart

  alias ElixirLolCodeWeb.{
    DDragon,
    ItemAdviceComponents,
    MetaComponents,
    MetaCrawlComponents,
    RankHistoryComponents
  }

  # ---------------------------------------------------------------------------
  # Rahmen
  # ---------------------------------------------------------------------------

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :class, :any, default: nil
  slot :actions
  slot :inner_block, required: true

  @doc "Kachel mit Überschrift."
  def tile(assigns) do
    ~H"""
    <section
      id={@id}
      class={["rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5", @class]}
    >
      <div class="mb-3 flex flex-wrap items-center justify-between gap-2">
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">{@title}</h2>
        <div :if={@actions != []} class="flex flex-wrap gap-3 text-sm">{render_slot(@actions)}</div>
      </div>
      {render_slot(@inner_block)}
    </section>
    """
  end

  # ---------------------------------------------------------------------------
  # Suche (Leerseite)
  # ---------------------------------------------------------------------------

  attr :form, :any, required: true
  attr :platforms, :list, required: true
  attr :error, :string, default: nil

  @doc "Suchformular Riot-ID + Server (gleiches Verhalten wie die Suche)."
  def search_form(assigns) do
    ~H"""
    <.form
      for={@form}
      id="search-form"
      phx-submit="search"
      class="mt-8 flex flex-col gap-3 rounded-2xl border border-slate-800 bg-slate-900/70 p-4 shadow-xl sm:flex-row"
    >
      <label for="riot_id" class="sr-only">Riot-ID</label>
      <input
        id="riot_id"
        name="riot_id"
        type="text"
        value={@form[:riot_id].value}
        placeholder="Name#TAG"
        autocomplete="off"
        class="flex-1 rounded-lg border border-slate-700 bg-slate-950 px-4 py-3 text-slate-100 placeholder-slate-500 focus:border-emerald-500 focus:ring-emerald-500"
      />
      <label for="platform" class="sr-only">Server</label>
      <select
        id="platform"
        name="platform"
        class="rounded-lg border border-slate-700 bg-slate-950 px-3 py-3 uppercase text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
      >
        {Phoenix.HTML.Form.options_for_select(@platforms, @form[:platform].value)}
      </select>
      <button
        type="submit"
        class="rounded-lg bg-emerald-500 px-6 py-3 font-semibold text-slate-950 transition hover:bg-emerald-400"
      >
        Suchen
      </button>
    </.form>
    <p :if={@error} id="search-error" class="mt-3 text-center text-sm text-rose-400">{@error}</p>
    """
  end

  # ---------------------------------------------------------------------------
  # Live-Game
  # ---------------------------------------------------------------------------

  attr :live, Live, required: true
  attr :matchup, :map, default: nil
  attr :version, :string, required: true
  attr :live_path, :string, required: true

  @doc "Kachel „Live-Game“ (volle Breite)."
  def live_tile(%{live: %Live{state: :in_game}} = assigns) do
    ~H"""
    <section
      id="dashboard-live"
      data-state="in_game"
      class="rounded-2xl border border-rose-500/60 bg-gradient-to-r from-rose-950/60 via-slate-900/80 to-slate-900/70 p-4 shadow-lg shadow-rose-950/40 sm:p-5"
    >
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div class="flex items-center gap-2">
          <span class="h-2.5 w-2.5 animate-pulse rounded-full bg-rose-500" />
          <h2 class="text-sm font-semibold uppercase tracking-wider text-rose-200">
            Live-Game · Du bist im Spiel
          </h2>
        </div>
        <span id="dashboard-live-clock" class="text-sm tabular-nums text-slate-300">
          {clock(@live.game_time)} · Level {@live.level} · {@live.kills}/{@live.deaths}/{@live.assists}
        </span>
      </div>

      <div class="mt-4 grid gap-4 md:grid-cols-3">
        <div id="dashboard-live-matchup" class="flex items-center gap-3">
          <.champ_icon version={@version} champion={@live.champion} size="h-12 w-12" />
          <div>
            <p class="text-lg font-semibold text-slate-100">{@live.champion_name || "?"}</p>
            <p class="text-sm text-slate-400">
              vs.
              <span :if={@live.opponent} id="dashboard-live-opponent" class="text-slate-200">
                {@live.opponent_name}
              </span>
              <span :if={!@live.opponent} class="text-slate-500">Lane-Gegner unbekannt</span>
              <span
                :if={@live.opponent_basis == :history}
                class="text-xs text-slate-500"
                title="Rolle nicht im Client – häufigster Lane-Gegner aus deiner Historie"
              >
                (vermutlich)
              </span>
            </p>
          </div>
          <.champ_icon
            :if={@live.opponent}
            version={@version}
            champion={@live.opponent}
            size="h-12 w-12"
          />
        </div>

        <div id="dashboard-live-winrate" class="text-sm">
          <p class="text-xs uppercase tracking-wide text-slate-500">Matchup-Winrate</p>
          <%= cond do %>
            <% !@live.opponent -> %>
              <p class="text-slate-500">Ohne Lane-Gegner keine Matchup-Werte.</p>
            <% @matchup == nil -> %>
              <p class="text-slate-500">Wird geladen …</p>
            <% true -> %>
              <p class="text-slate-200">
                Du:
                <span :if={@matchup.record.games > 0} class="font-semibold tabular-nums">
                  {pct(@matchup.record.win_rate)} ({@matchup.record.games} Spiele)
                </span>
                <span :if={@matchup.record.games == 0} class="text-slate-500">
                  noch nie gespielt
                </span>
              </p>
              <p :if={@matchup.meta} id="dashboard-live-meta">
                <MetaComponents.meta_vs_own blended={@matchup.meta.win_rate} />
              </p>
              <p :if={!@matchup.meta} class="text-xs text-slate-500">Keine Meta-Daten zum Duell.</p>
          <% end %>
        </div>

        <div id="dashboard-live-item" class="text-sm">
          <p class="text-xs uppercase tracking-wide text-slate-500">Nächstes Item</p>
          <%= if @live.advice && @live.advice.next_item do %>
            <div class="mt-1 flex items-center gap-2">
              <img
                src={
                  DDragon.item_icon_url(@live.advice.version || @version, @live.advice.next_item.key)
                }
                alt=""
                class="h-8 w-8 rounded bg-slate-800"
              />
              <div>
                <p class="flex flex-wrap items-center gap-2 font-semibold text-slate-100">
                  {@live.advice.next_item.label}
                  <ItemAdviceComponents.tier_badge
                    :if={@live.advice.next_tier}
                    tier={@live.advice.next_tier}
                  />
                </p>
                <p :if={@live.advice.target_cost} class="text-xs text-slate-400">
                  noch {gold(@live.advice.target_cost)} Gold · du hast {gold(@live.advice.gold)}
                </p>
              </div>
            </div>
          <% else %>
            <p class="text-slate-500">Noch keine Empfehlung.</p>
          <% end %>
          <div
            :if={@live.advice && @live.advice.situational != []}
            id="dashboard-live-situational"
            class="mt-3"
          >
            <p class="text-xs uppercase tracking-wide text-slate-500">Situativ empfohlen</p>
            <ItemAdviceComponents.situational
              id="dashboard-situational"
              recommendations={@live.advice.situational}
              version={@live.advice.version || @version}
              limit={1}
              size={:compact}
              class="mt-1"
            />
          </div>
        </div>
      </div>

      <div class="mt-4 text-right">
        <.link
          id="dashboard-live-link"
          navigate={@live_path}
          class="text-sm font-medium text-rose-200 hover:text-white"
        >
          Zur Live-Seite →
        </.link>
      </div>
    </section>
    """
  end

  def live_tile(assigns) do
    ~H"""
    <section
      id="dashboard-live"
      data-state={@live.state}
      class="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-slate-800 bg-slate-900/50 px-4 py-3 sm:px-5"
    >
      <div class="flex items-center gap-2">
        <span class="h-2 w-2 rounded-full bg-slate-600" />
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-500">Live-Game</h2>
        <span id="dashboard-live-text" class="text-sm text-slate-400">{live_text(@live)}</span>
      </div>
      <.link navigate={@live_path} class="text-xs text-slate-500 hover:text-slate-300">
        Live-Seite
      </.link>
    </section>
    """
  end

  defp live_text(%Live{state: :checking}), do: "Prüfe League-Client …"

  defp live_text(%Live{state: :other_player, other_riot_id: id}),
    do: "Nicht im Spiel – am PC spielt gerade #{id || "jemand anderes"}."

  defp live_text(_live), do: "Nicht im Spiel"

  # ---------------------------------------------------------------------------
  # Deine Form
  # ---------------------------------------------------------------------------

  attr :overview, :map, required: true
  attr :now, DateTime, required: true
  attr :profile_path, :string, required: true
  attr :insights_path, :string, required: true

  @doc "Kachel „Deine Form“."
  def form_tile(assigns) do
    assigns = assign(assigns, form: assigns.overview.form, chart: assigns.overview.rank)

    ~H"""
    <.tile id="dashboard-form" title="Deine Form">
      <:actions>
        <.link navigate={@profile_path} class="text-emerald-400 hover:text-emerald-300">Spiele</.link>
        <.link navigate={@insights_path} class="text-emerald-400 hover:text-emerald-300">
          Erkenntnisse
        </.link>
      </:actions>

      <div id="dashboard-rank" class="flex items-end justify-between gap-3">
        <div>
          <p class="text-xs text-slate-500">Solo/Duo</p>
          <p :if={@chart.current} class="text-lg font-semibold text-slate-100">
            {RankHistoryComponents.rank_label(@chart.current)}
          </p>
          <p :if={!@chart.current} class="text-sm text-slate-500">Noch kein Rang aufgezeichnet.</p>
          <p
            :if={@chart.enough_data?}
            class={["text-xs tabular-nums", diff_class(@chart.delta_lp)]}
          >
            {signed(@chart.delta_lp)} LP seit {date(@chart.first.recorded_at)}
          </p>
        </div>
        <.sparkline :if={@chart.enough_data?} chart={@chart} />
      </div>

      <dl class="mt-4 grid grid-cols-2 gap-3 text-sm">
        <div id="dashboard-winrate" class="rounded-lg bg-slate-950/60 px-3 py-2">
          <dt class="text-xs text-slate-500">Letzte {@form.recent_games} Spiele</dt>
          <dd class={[
            "text-lg font-semibold tabular-nums",
            MetaComponents.win_rate_class(@form.recent_win_rate)
          ]}>
            {pct(@form.recent_win_rate)}
          </dd>
          <dd :if={@form.recent_games > 0} class="text-xs text-slate-500">
            {@form.recent_wins} S · {@form.recent_games - @form.recent_wins} N
          </dd>
        </div>
        <div id="dashboard-streak" class="rounded-lg bg-slate-950/60 px-3 py-2">
          <dt class="text-xs text-slate-500">Serie</dt>
          <dd class={["text-lg font-semibold", streak_class(@form.streak)]}>
            {streak_text(@form.streak)}
          </dd>
        </div>
      </dl>

      <p
        :if={@overview.hint}
        id="dashboard-hint"
        class="mt-3 rounded-lg border border-amber-900/50 bg-amber-950/30 px-3 py-2 text-sm text-amber-100"
      >
        {@overview.hint.text}
      </p>

      <p :if={@form.total_games == 0} class="mt-3 text-sm text-slate-500">
        Noch keine gespeicherten Spiele – starte einen Sync auf der Profilseite.
      </p>
    </.tile>
    """
  end

  attr :chart, Chart, required: true

  # Mini-Verlauf: Punkte auf 120×36 skaliert.
  defp sparkline(assigns) do
    assigns = assign(assigns, :points, spark_points(assigns.chart))

    ~H"""
    <svg
      id="dashboard-rank-sparkline"
      viewBox="0 0 120 36"
      class="h-9 w-32 shrink-0"
      role="img"
      aria-label="LP-Verlauf"
    >
      <polyline
        points={@points}
        fill="none"
        stroke="currentColor"
        stroke-width="2"
        class="text-emerald-400"
      />
    </svg>
    """
  end

  defp spark_points(%Chart{points: points}) do
    scores = Enum.map(points, & &1.score)
    {min, max} = Enum.min_max(scores)
    span = max(max - min, 1)
    last = max(length(scores) - 1, 1)

    scores
    |> Enum.with_index()
    |> Enum.map_join(" ", fn {score, i} ->
      x = Float.round(i * 120 / last, 1)
      y = Float.round(34 - (score - min) * 32 / span, 1)
      "#{x},#{y}"
    end)
  end

  defp streak_text(nil), do: "–"
  defp streak_text(%{kind: :win, count: 1}), do: "1 Sieg"
  defp streak_text(%{kind: :win, count: n}), do: "#{n} Siege in Folge"
  defp streak_text(%{kind: :loss, count: 1}), do: "1 Niederlage"
  defp streak_text(%{kind: :loss, count: n}), do: "#{n} Niederlagen in Folge"

  defp streak_class(%{kind: :win}), do: "text-emerald-400"
  defp streak_class(%{kind: :loss}), do: "text-rose-400"
  defp streak_class(_), do: "text-slate-400"

  # ---------------------------------------------------------------------------
  # Champions im Patch
  # ---------------------------------------------------------------------------

  attr :overview, :map, required: true

  @doc "Kachel „Deine Champions im Patch“."
  def champions_tile(assigns) do
    assigns =
      assign(assigns,
        rows: assigns.overview.champions,
        source: Enum.find_value(assigns.overview.champions, &(&1.meta && &1.meta.source))
      )

    ~H"""
    <.tile id="dashboard-champions" title="Deine Champions im Patch">
      <:actions>
        <.link navigate={~p"/meta"} class="text-emerald-400 hover:text-emerald-300">Meta</.link>
      </:actions>

      <p :if={@rows == []} class="text-sm text-slate-500">
        Noch keine Mid/Top-Spiele gespeichert.
      </p>

      <ul :if={@rows != []} class="space-y-2">
        <li
          :for={row <- @rows}
          id={"dashboard-champion-#{row.champion}"}
          class="flex items-center gap-3 rounded-lg bg-slate-950/60 px-3 py-2"
        >
          <.champ_icon version={@overview.version} champion={row.champion} size="h-9 w-9" />
          <div class="min-w-0 flex-1">
            <.link
              navigate={MetaComponents.detail_path(row.champion, row.role, %{})}
              class="font-medium text-slate-100 hover:text-emerald-300"
            >
              {name(@overview.names, row.champion)}
            </.link>
            <span class="text-xs text-slate-500">{MetaComponents.role_label(row.role)}</span>
            <p class="text-xs tabular-nums text-slate-400">
              Du: <span class={MetaComponents.win_rate_class(row.win_rate)}>{pct(row.win_rate)}</span>
              ({row.games})
              <span :if={row.meta && row.meta.win_rate}>
                · Meta:
                <span class={MetaComponents.win_rate_class(row.meta.win_rate)}>
                  {pct(row.meta.win_rate)}
                </span>
                ({MetaComponents.int(row.meta.games)})
              </span>
            </p>
          </div>
          <span
            :if={row.meta}
            id={"dashboard-strength-#{row.champion}"}
            class={[
              "whitespace-nowrap rounded-full px-2 py-0.5 text-xs",
              strength_class(row.strength)
            ]}
          >
            {Dashboard.strength_label(row.strength)}
          </span>
        </li>
      </ul>

      <p :if={@source} class="mt-2">
        <MetaComponents.meta_source source={@source} />
      </p>
      <p :if={@rows != [] && !@source} id="dashboard-no-meta" class="mt-2 text-xs text-slate-500">
        Noch keine Meta-Daten – nur deine eigenen Werte.
      </p>
    </.tile>
    """
  end

  defp strength_class(:strong), do: "bg-emerald-500/15 text-emerald-300"
  defp strength_class(:weak), do: "bg-rose-500/15 text-rose-300"
  defp strength_class(:average), do: "bg-slate-700/60 text-slate-300"
  defp strength_class(_), do: "bg-slate-800 text-slate-500"

  # ---------------------------------------------------------------------------
  # Daten & Crawler
  # ---------------------------------------------------------------------------

  attr :player, :map, required: true
  attr :sync, :map, required: true
  attr :crawl, CrawlStatus, default: nil
  attr :storage, ElixirLolCode.MetaRetention.Storage, default: nil
  attr :budget, :map, default: nil
  attr :key_state, :atom, required: true
  attr :now, DateTime, required: true
  attr :profile_path, :string, required: true

  @doc "Kachel „Daten & Crawler“."
  def data_tile(assigns) do
    ~H"""
    <.tile id="dashboard-data" title="Daten & Crawler">
      <p
        :if={@key_state != :ok}
        id="dashboard-api-key"
        data-state={@key_state}
        class="mb-3 rounded-lg border border-rose-900/60 bg-rose-950/50 px-3 py-2 text-sm text-rose-200"
      >
        <span class="font-semibold">API-Key erneuern:</span>
        {key_text(@key_state)}
      </p>

      <div id="dashboard-sync" data-state={@sync.state} class="text-sm">
        <div class="flex items-center justify-between gap-2">
          <span class="text-slate-400">Dein Sync</span>
          <span class={["rounded-full px-2 py-0.5 text-xs", sync_class(@sync.state)]}>
            {sync_label(@sync.state)}
          </span>
        </div>
        <p class="mt-1 text-xs text-slate-500">
          Letzter Sync:
          <span id="dashboard-last-sync" class="text-slate-300">{Dashboard.ago(
            @player.last_synced_at,
            @now
          )}</span>
          · {MetaComponents.int(@sync.stored_total)} Spiele gespeichert
          <span :if={@sync.state in [:syncing, :backfilling]}>· {@sync.fetched} neu</span>
        </p>
        <.link navigate={@profile_path} class="text-xs text-emerald-400 hover:text-emerald-300">
          Sync verwalten
        </.link>
      </div>

      <div
        :if={@crawl}
        id="dashboard-crawl"
        data-state={@crawl.state}
        class="mt-4 border-t border-slate-800 pt-3 text-sm"
      >
        <div class="flex items-center justify-between gap-2">
          <div class="flex items-center gap-2">
            <span class={["h-2 w-2 rounded-full", crawl_dot(@crawl.state)]} />
            <span class="text-slate-400">Meta-Crawler</span>
            <span id="dashboard-crawl-state" class="text-slate-200">
              {MetaCrawlComponents.state_label(@crawl.state)}
            </span>
          </div>
          <button
            :if={@crawl.state in [:running, :waiting, :error]}
            id="dashboard-crawl-pause"
            type="button"
            phx-click="crawl_pause"
            class="rounded-lg border border-slate-700 px-2.5 py-1 text-xs text-slate-300 hover:border-amber-500 hover:text-amber-300"
          >
            Pausieren
          </button>
          <button
            :if={@crawl.state == :paused}
            id="dashboard-crawl-resume"
            type="button"
            phx-click="crawl_resume"
            class="rounded-lg bg-emerald-600 px-2.5 py-1 text-xs font-medium text-white hover:bg-emerald-500"
          >
            Fortsetzen
          </button>
        </div>
        <dl class="mt-2 grid grid-cols-3 gap-2 text-center">
          <div class="rounded-lg bg-slate-950/60 px-2 py-1.5">
            <dt class="text-[11px] text-slate-500">Gezählt</dt>
            <dd id="dashboard-crawl-done" class="font-semibold tabular-nums text-slate-100">
              {MetaComponents.int(Map.get(@crawl.counts, :done, 0))}
            </dd>
          </div>
          <div class="rounded-lg bg-slate-950/60 px-2 py-1.5">
            <dt class="text-[11px] text-slate-500">Letzte Stunde</dt>
            <dd id="dashboard-crawl-hour" class="font-semibold tabular-nums text-slate-100">
              {MetaComponents.int(@crawl.matches_last_hour)}
            </dd>
          </div>
          <div class="rounded-lg bg-slate-950/60 px-2 py-1.5">
            <dt class="text-[11px] text-slate-500">Warteschlange</dt>
            <dd id="dashboard-crawl-pending" class="font-semibold tabular-nums text-slate-100">
              {MetaComponents.int(Map.get(@crawl.counts, :pending, 0))}
            </dd>
          </div>
        </dl>
        <p
          :if={@crawl.state == :error && @crawl.last_error}
          id="dashboard-crawl-error"
          class="mt-2 text-xs text-rose-300"
        >
          {@crawl.last_error}
        </p>
        <MetaCrawlComponents.storage_line
          :if={@storage}
          id="dashboard-storage"
          storage={@storage}
          now={@now}
        />
      </div>
      <p :if={!@crawl} class="mt-4 border-t border-slate-800 pt-3 text-xs text-slate-500">
        Crawler-Status wird geladen …
      </p>

      <div :if={@budget} id="dashboard-budget" class="mt-4 border-t border-slate-800 pt-3 text-xs">
        <div class="flex items-baseline justify-between gap-2">
          <span class="text-slate-400">Riot-Kontingent · {String.upcase(to_string(@budget.key))}</span>
          <span class="tabular-nums text-slate-300">
            {MetaComponents.int(@budget.hour_remaining)} / {MetaComponents.int(@budget.hour_capacity)} pro Stunde frei
          </span>
        </div>
        <div class="mt-1.5 h-1.5 overflow-hidden rounded-full bg-slate-800">
          <div
            class={["h-full rounded-full", budget_class(budget_percent(@budget))]}
            style={"width: #{budget_percent(@budget)}%"}
          />
        </div>
        <p :if={@budget.blocked_ms > 0} class="mt-1 text-amber-300">
          Pause nach Rate-Limit: noch {div(@budget.blocked_ms + 999, 1000)} s
        </p>
      </div>
    </.tile>
    """
  end

  defp key_text(:missing), do: "Kein Riot-API-Key gesetzt (Umgebungsvariable RIOT_API_KEY)."

  defp key_text(:invalid),
    do: "Riot lehnt den API-Key ab – ungültig oder abgelaufen (Dev-Keys gelten 24 h)."

  defp key_text(_), do: ""

  defp sync_label(:idle), do: "Bereit"
  defp sync_label(:syncing), do: "Synchronisiert …"
  defp sync_label(:backfilling), do: "Lädt Historie …"
  defp sync_label(:error), do: "Fehler"
  defp sync_label(_), do: "–"

  defp sync_class(:idle), do: "bg-slate-800 text-slate-300"
  defp sync_class(:error), do: "bg-rose-500/15 text-rose-300"
  defp sync_class(_running), do: "animate-pulse bg-sky-500/15 text-sky-300"

  defp crawl_dot(:running), do: "animate-pulse bg-emerald-400"
  defp crawl_dot(:waiting), do: "bg-sky-400"
  defp crawl_dot(:paused), do: "bg-amber-400"
  defp crawl_dot(:error), do: "bg-rose-500"
  defp crawl_dot(_), do: "bg-slate-600"

  defp budget_percent(%{hour_capacity: 0}), do: 0
  defp budget_percent(budget), do: round(budget.hour_remaining * 100 / budget.hour_capacity)

  defp budget_class(percent) when percent >= 50, do: "bg-emerald-500"
  defp budget_class(percent) when percent >= 20, do: "bg-amber-400"
  defp budget_class(_percent), do: "bg-rose-500"

  # ---------------------------------------------------------------------------
  # Helfer
  # ---------------------------------------------------------------------------

  attr :version, :string, required: true
  attr :champion, :string, default: nil
  attr :size, :string, required: true

  defp champ_icon(assigns) do
    ~H"""
    <img
      :if={@champion}
      src={DDragon.champion_icon_url(@version, @champion)}
      alt=""
      class={[@size, "shrink-0 rounded-lg bg-slate-800"]}
    />
    """
  end

  defp name(names, id), do: Map.get(names, id, id)

  defp pct(nil), do: "–"

  defp pct(value) when is_number(value),
    do:
      (value / 1)
      |> Float.round(1)
      |> :erlang.float_to_binary(decimals: 1)
      |> String.replace(".", ",")
      |> Kernel.<>(" %")

  defp signed(n) when is_integer(n) and n > 0, do: "+#{n}"
  defp signed(n), do: to_string(n)

  defp diff_class(n) when n > 0, do: "text-emerald-400"
  defp diff_class(n) when n < 0, do: "text-rose-400"
  defp diff_class(_), do: "text-slate-400"

  defp gold(nil), do: "–"
  defp gold(n), do: MetaComponents.int(n)

  defp clock(seconds) when is_number(seconds) do
    total = trunc(seconds)
    "#{div(total, 60)}:#{total |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  defp clock(_), do: "0:00"

  defp date(nil), do: "–"
  defp date(%DateTime{} = at), do: Calendar.strftime(at, "%d.%m. %H:%M")
end
