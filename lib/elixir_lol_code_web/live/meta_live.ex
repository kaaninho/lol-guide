defmodule ElixirLolCodeWeb.MetaLive do
  @moduledoc """
  Meta-Ansicht (`/meta`, `/meta/:champion`): Tierliste je Rolle aus den vom Meta-Crawler
  gesammelten Silber/Gold-Spielen, Champion-Detail (Matchups, Builds) und oben das
  Status-Panel des Crawlers (live über `MetaCrawl.subscribe/0`).

  Alle Filter stehen in der URL (`role`, `tier`, `sort`, `pool`, `low`), ausgewertet in
  `handle_params/3`.
  """
  use ElixirLolCodeWeb, :live_view

  import ElixirLolCodeWeb.InsightsComponents,
    only: [section_card: 1, pct: 1, num: 1, confidence_help: 0]

  import ElixirLolCodeWeb.BuildsComponents, only: [build_table: 1]
  import ElixirLolCodeWeb.MetaComponents
  import ElixirLolCodeWeb.MetaCrawlComponents, only: [crawl_status: 1]

  alias ElixirLolCode.{MetaBoard, MetaCrawl, MetaRetention, PatchDiff}
  alias ElixirLolCode.MetaBoard.Core, as: BoardCore
  alias ElixirLolCodeWeb.{DDragon, PatchDiffComponents}

  # Neue Crawler-Daten lösen höchstens so oft ein Neuladen der Tabellen aus.
  @reload_after_ms 30_000

  @impl true
  def mount(_params, _session, socket) do
    socket =
      if connected?(socket) do
        MetaCrawl.subscribe()
        MetaRetention.subscribe()
        start_async(socket, :storage, fn -> MetaRetention.storage() end)
      else
        socket
      end

    {:ok,
     socket
     |> assign(:page_title, "Meta")
     |> assign(:crawl, MetaCrawl.status())
     |> assign(:storage, nil)
     |> assign(:pool, MetaBoard.pool())
     |> assign(:reload_scheduled, false)
     |> assign(:version, DDragon.default_version())}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = %{
      role: BoardCore.parse_role(params["role"]),
      tier: tier_param(params["tier"]),
      sort: BoardCore.parse_sort(params["sort"]),
      only_pool: params["pool"] == "1",
      show_low: params["low"] == "1"
    }

    {:noreply,
     socket
     |> assign(:filters, filters)
     |> assign(:champion, params["champion"])
     |> load()}
  end

  defp load(socket) do
    %{filters: filters, champion: champion, pool: pool} = socket.assigns

    opts = [
      role: filters.role,
      tiers: BoardCore.parse_tiers(filters.tier),
      sort: filters.sort,
      pool: pool,
      only_pool: filters.only_pool
    ]

    total = MetaBoard.total_games()

    socket
    |> assign(:total_games, total)
    |> assign(:tier_list, if(champion, do: nil, else: MetaBoard.tier_list(opts)))
    |> assign(:detail, if(champion, do: MetaBoard.champion(champion, opts)))
    |> assign(:patch_diff, if(champion, do: PatchDiff.detail(champion, filters.role)))
    |> assign(:page_title, if(champion, do: "Meta · #{champion}", else: "Meta"))
  end

  @impl true
  def handle_event("filter", params, socket) do
    filters = socket.assigns.filters

    filters = %{
      filters
      | tier: tier_param(Map.get(params, "tier", filters.tier)),
        sort: BoardCore.parse_sort(Map.get(params, "sort", Atom.to_string(filters.sort))),
        only_pool: Map.get(params, "pool") == "true",
        show_low: Map.get(params, "low") == "true"
    }

    {:noreply,
     push_patch(socket,
       to: meta_path(socket.assigns.champion, filters.role, link_params(filters))
     )}
  end

  def handle_event("crawl_pause", _params, socket) do
    :ok = MetaCrawl.pause()
    {:noreply, assign(socket, :crawl, MetaCrawl.status())}
  end

  def handle_event("crawl_resume", _params, socket) do
    :ok = MetaCrawl.resume()
    {:noreply, assign(socket, :crawl, MetaCrawl.status())}
  end

  @impl true
  def handle_info({:meta_crawl, status}, socket) do
    socket = assign(socket, :crawl, status)
    counted = status.patches |> Enum.map(& &1.games) |> Enum.sum()

    cond do
      counted == socket.assigns.total_games ->
        {:noreply, socket}

      socket.assigns.total_games == 0 ->
        {:noreply, load(socket)}

      socket.assigns.reload_scheduled ->
        {:noreply, socket}

      true ->
        Process.send_after(self(), :reload, @reload_after_ms)
        {:noreply, assign(socket, :reload_scheduled, true)}
    end
  end

  def handle_info(:reload, socket) do
    {:noreply, socket |> assign(:reload_scheduled, false) |> load()}
  end

  def handle_info({:meta_retention, storage}, socket),
    do: {:noreply, assign(socket, :storage, storage)}

  @impl true
  def handle_async(:storage, {:ok, storage}, socket),
    do: {:noreply, assign(socket, :storage, socket.assigns.storage || storage)}

  def handle_async(:storage, {:exit, _reason}, socket), do: {:noreply, socket}

  defp tier_param(tier) when tier in ["SILVER", "GOLD"], do: tier
  defp tier_param(_), do: ""

  defp link_params(filters) do
    %{
      "tier" => filters.tier,
      "sort" => if(filters.sort != :confidence, do: Atom.to_string(filters.sort)),
      "pool" => if(filters.only_pool, do: "1"),
      "low" => if(filters.show_low, do: "1")
    }
  end

  defp meta_path(champion, role, params) do
    query = params |> Map.put("role", role) |> Map.reject(fn {_k, v} -> v in [nil, ""] end)

    case champion do
      nil -> ~p"/meta?#{query}"
      champion -> ~p"/meta/#{champion}?#{query}"
    end
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :link_params, link_params(assigns.filters))

    ~H"""
    <div id="meta-page" class="space-y-6">
      <header class="flex flex-wrap items-end justify-between gap-3">
        <div class="min-w-0">
          <p class="text-sm text-slate-400">Meta · EUW Silber/Gold</p>
          <h1 class="truncate text-2xl font-bold text-slate-100 sm:text-3xl">
            <%= if @detail do %>
              {@detail.label}
              <span class="ml-1 rounded bg-slate-800 px-2 py-0.5 align-middle text-sm font-normal text-slate-400">
                {role_label(@filters.role)}
              </span>
            <% else %>
              Tierliste
            <% end %>
          </h1>
        </div>
        <.link
          :if={@detail}
          id="meta-back"
          patch={meta_path(nil, @filters.role, @link_params)}
          class="rounded-lg bg-slate-800 px-4 py-2 text-sm text-slate-100 hover:bg-slate-700"
        >
          Zur Tierliste
        </.link>
      </header>

      <.crawl_status status={@crawl} storage={@storage} />

      <nav id="meta-roles" class="flex flex-wrap gap-2">
        <.link
          :for={{label, role} <- roles()}
          id={"meta-role-#{role}"}
          patch={meta_path(@champion, role, @link_params)}
          class={[
            "rounded-lg px-3 py-1.5 text-sm",
            if(role == @filters.role,
              do: "bg-emerald-600 font-medium text-white",
              else: "bg-slate-800 text-slate-300 hover:bg-slate-700"
            )
          ]}
        >
          {label}
        </.link>
      </nav>

      <form
        id="meta-filter"
        phx-change="filter"
        class="flex flex-col gap-3 rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:flex-row sm:items-end"
      >
        <label class="text-sm text-slate-400">
          Liga
          <select
            name="tier"
            class="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
          >
            {Phoenix.HTML.Form.options_for_select(
              [{"Silber + Gold", ""}, {"Silber", "SILVER"}, {"Gold", "GOLD"}],
              @filters.tier
            )}
          </select>
        </label>
        <label :if={!@detail} class="text-sm text-slate-400">
          Sortierung
          <select
            name="sort"
            class="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
          >
            {Phoenix.HTML.Form.options_for_select(
              [
                {"Vorsichtige Winrate", "confidence"},
                {"Winrate", "win_rate"},
                {"Spiele", "games"},
                {"Pick-Rate", "pick_rate"}
              ],
              Atom.to_string(@filters.sort)
            )}
          </select>
        </label>
        <label :if={!@detail} class="flex items-center gap-2 text-sm text-slate-300">
          <input type="hidden" name="pool" value="false" />
          <input
            type="checkbox"
            name="pool"
            value="true"
            checked={@filters.only_pool}
            class="rounded border-slate-600 bg-slate-950 text-emerald-500"
          /> Nur dein Pool
        </label>
        <label :if={!@detail} class="flex items-center gap-2 text-sm text-slate-300">
          <input type="hidden" name="low" value="false" />
          <input
            type="checkbox"
            name="low"
            value="true"
            checked={@filters.show_low}
            class="rounded border-slate-600 bg-slate-950 text-emerald-500"
          /> Auch wenige Daten zeigen
        </label>
        <input :if={@detail} type="hidden" name="pool" value={to_string(@filters.only_pool)} />
        <input :if={@detail} type="hidden" name="low" value={to_string(@filters.show_low)} />
      </form>

      <div
        :if={@total_games == 0}
        id="meta-empty"
        class="mx-auto mt-8 max-w-lg rounded-2xl border border-slate-800 bg-slate-900/70 p-8 text-center"
      >
        <h2 class="text-lg font-semibold text-slate-100">Noch keine Meta-Daten</h2>
        <p class="mt-2 text-sm text-slate-400">
          Der Crawler sammelt gerade Spiele – erste Werte nach etwa {BoardCore.first_values_games()} Spielen.
        </p>
      </div>

      <.tier_list_view
        :if={@total_games > 0 && @tier_list}
        list={@tier_list}
        version={@version}
        show_low={@filters.show_low}
        link_params={@link_params}
      />

      <.detail_view :if={@total_games > 0 && @detail} detail={@detail} />

      <PatchDiffComponents.patch_section
        :if={@total_games > 0 && @detail && @patch_diff}
        diff={@patch_diff.diff}
        new_patch?={@patch_diff.new_patch?}
        static={@detail.static}
        label={@detail.label}
      />
    </div>
    """
  end

  attr :list, :any, required: true
  attr :version, :string, required: true
  attr :show_low, :boolean, required: true
  attr :link_params, :map, required: true

  defp tier_list_view(assigns) do
    ~H"""
    <section id="meta-tier-list" class="space-y-3">
      <p id="meta-tier-summary" class="text-sm text-slate-400">
        {role_label(@list.role)} · {tiers_label(@list.tiers)} · {patches_label(@list.patches)} · {@list.counted_games} gezählte Spiele · ab {@list.min_games} Spielen in der Rolle
      </p>

      <p
        :if={@list.rows == []}
        id="meta-tier-thin"
        class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 text-sm text-slate-400"
      >
        Noch kein Champion hat in dieser Rolle {@list.min_games} Spiele.
        <span :if={@list.low_sample_rows != [] && !@show_low}>
          „Auch wenige Daten zeigen“ blendet {length(@list.low_sample_rows)} Champions mit weniger Spielen ein.
        </span>
      </p>

      <.tier_table
        :if={@list.rows != []}
        id="meta-tier-table"
        rows={@list.rows}
        version={@version}
        role={@list.role}
        link_params={@link_params}
      />

      <div :if={@show_low && @list.low_sample_rows != []} class="space-y-2">
        <h3 class="text-sm font-semibold uppercase tracking-wider text-slate-500">Wenige Daten</h3>
        <.tier_table
          id="meta-low-table"
          rows={@list.low_sample_rows}
          version={@version}
          role={@list.role}
          link_params={@link_params}
        />
      </div>

      <p class="text-xs text-slate-500">
        * Vorsichtige Winrate: {confidence_help()} Pick-Rate = Spiele des Champions in der Rolle ÷ gezählte Spiele.
      </p>
    </section>
    """
  end

  attr :detail, :any, required: true

  defp detail_view(assigns) do
    ~H"""
    <section id="meta-detail" class="space-y-6">
      <div class="flex flex-wrap items-center gap-4 rounded-2xl border border-slate-800 bg-slate-900/70 p-4">
        <img
          src={DDragon.champion_icon_url(@detail.static.version, @detail.champion)}
          alt=""
          class="h-14 w-14 rounded-lg border border-slate-700"
        />
        <div :if={@detail.stats} id="meta-detail-stats" class="flex flex-wrap gap-6 text-sm">
          <div>
            <p class="text-xs text-slate-500">Spiele</p>
            <p class="text-lg font-semibold tabular-nums text-slate-100">{@detail.stats.games}</p>
          </div>
          <div>
            <p class="text-xs text-slate-500">Winrate</p>
            <p class={["text-lg font-semibold tabular-nums", win_rate_class(@detail.stats.win_rate)]}>
              {pct(@detail.stats.win_rate)}
            </p>
          </div>
          <div>
            <p class="text-xs text-slate-500" title={confidence_help()}>Vorsichtig</p>
            <p class="text-lg font-semibold tabular-nums text-slate-100">
              {pct(@detail.stats.confidence)}
            </p>
          </div>
          <div>
            <p class="text-xs text-slate-500">Pick-Rate</p>
            <p class="text-lg font-semibold tabular-nums text-slate-100">
              {pct(@detail.stats.pick_rate)}
            </p>
          </div>
          <div>
            <p class="text-xs text-slate-500">Ø K / D / A</p>
            <p class="text-lg font-semibold tabular-nums text-slate-100">
              {num(@detail.stats.kills)} / {num(@detail.stats.deaths)} / {num(@detail.stats.assists)}
            </p>
          </div>
          <div>
            <p class="text-xs text-slate-500">Schaden</p>
            <div class="mt-2"><.damage_bar damage={@detail.stats.damage} /></div>
          </div>
        </div>
        <p :if={!@detail.stats} id="meta-detail-none" class="text-sm text-slate-400">
          Für {@detail.label} gibt es in dieser Rolle noch keine gezählten Spiele.
        </p>
        <p class="w-full text-xs text-slate-500">
          {tiers_label(@detail.tiers)} · {patches_label(@detail.patches)}
        </p>
      </div>

      <div class="grid gap-6 lg:grid-cols-2">
        <.section_card id="meta-good-matchups" title="Gute Matchups">
          <:subtitle>Gegen diese Champions gewinnt {@detail.label} am verlässlichsten.</:subtitle>
          <.matchup_table
            id="meta-good-matchups-table"
            rows={@detail.good_matchups}
            version={@detail.static.version}
          />
        </.section_card>
        <.section_card id="meta-bad-matchups" title="Schwere Matchups">
          <:subtitle>Gegen diese Champions verliert {@detail.label} am häufigsten.</:subtitle>
          <.matchup_table
            id="meta-bad-matchups-table"
            rows={@detail.bad_matchups}
            version={@detail.static.version}
          />
        </.section_card>

        <.section_card id="meta-core" title="Item-Kerne" class="lg:col-span-2">
          <:subtitle>Die ersten drei fertigen Items in Kaufreihenfolge.</:subtitle>
          <.build_table
            id="meta-core-table"
            rows={@detail.builds.core}
            kind={:item_core}
            static={@detail.static}
            label="Kern"
          />
        </.section_card>
        <.section_card id="meta-first-item" title="Erstes Item">
          <.build_table
            id="meta-first-item-table"
            rows={@detail.builds.first_item}
            kind={:item}
            static={@detail.static}
            label="Item"
          />
        </.section_card>
        <.section_card id="meta-keystone" title="Keystones">
          <.build_table
            id="meta-keystone-table"
            rows={@detail.builds.keystone}
            kind={:keystone}
            static={@detail.static}
            label="Keystone"
          />
        </.section_card>
        <.section_card id="meta-spells" title="Beschwörerzauber">
          <.build_table
            id="meta-spells-table"
            rows={@detail.builds.spells}
            kind={:spells}
            static={@detail.static}
            label="Zauber"
          />
        </.section_card>
        <.section_card id="meta-skills" title="Skill-Reihenfolge">
          <.build_table
            id="meta-skills-table"
            rows={@detail.builds.skill_order}
            kind={:skills}
            static={@detail.static}
            label="Max-Reihenfolge"
          />
        </.section_card>

        <.section_card id="meta-all-matchups" title="Alle Matchups" class="lg:col-span-2">
          <:subtitle>
            Häufigste Lane-Gegner zuerst; Ø Differenzen nur aus Spielen mit Timeline.
          </:subtitle>
          <.matchup_table
            id="meta-all-matchups-table"
            rows={@detail.matchups}
            version={@detail.static.version}
            empty="Noch keine Lane-Duelle gezählt."
          />
        </.section_card>
      </div>
    </section>
    """
  end
end
