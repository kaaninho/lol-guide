defmodule ElixirLolCodeWeb.PatchDiffComponents do
  @moduledoc """
  „Was der Patch für deine Champions geändert hat“ (`ElixirLolCode.PatchDiff`):
  kompakte Kachel für die Übersicht (`patch_tile/1`) und der Abschnitt „Änderung zum
  Vorpatch“ auf der Meta-Champion-Seite (`patch_section/1`). Reine Funktionskomponenten.
  """
  use ElixirLolCodeWeb, :html

  import ElixirLolCodeWeb.InsightsComponents, only: [section_card: 1, pct: 1, num: 1]

  alias ElixirLolCode.PatchDiff.{BuildShift, ChampionDiff, Overview}
  alias ElixirLolCode.PatchDiff.Core, as: PatchCore
  alias ElixirLolCodeWeb.{DashboardComponents, DDragon, MetaComponents}

  @cdn "https://ddragon.leagueoflegends.com/cdn"

  # ---------------------------------------------------------------------------
  # Kachel (Übersicht)
  # ---------------------------------------------------------------------------

  attr :result, :any,
    required: true,
    doc: "`Phoenix.LiveView.AsyncResult` mit `PatchDiff.Overview`"

  attr :version, :string, required: true
  attr :class, :any, default: nil

  @doc "Kachel „Patch X vs. Y für deine Champions“."
  def patch_tile(assigns) do
    ~H"""
    <.async_result :let={overview} assign={@result}>
      <:loading>
        <DashboardComponents.tile id="dashboard-patch" title="Patch-Änderungen" class={@class}>
          <p class="text-sm text-slate-500">Wird geladen …</p>
        </DashboardComponents.tile>
      </:loading>
      <:failed>
        <DashboardComponents.tile id="dashboard-patch" title="Patch-Änderungen" class={@class}>
          <p class="text-sm text-slate-500">Konnte nicht geladen werden.</p>
        </DashboardComponents.tile>
      </:failed>
      <.tile_body overview={overview} version={@version} class={@class} />
    </.async_result>
    """
  end

  attr :overview, Overview, required: true
  attr :version, :string, required: true
  attr :class, :any, default: nil

  defp tile_body(assigns) do
    ~H"""
    <DashboardComponents.tile id="dashboard-patch" title={tile_title(@overview)} class={@class}>
      <p
        :if={@overview.new_patch?}
        id="dashboard-patch-new"
        class="mb-2 rounded-lg bg-amber-950/40 px-3 py-2 text-xs text-amber-300"
      >
        Neuer Patch – noch wenige Daten ({MetaComponents.int(@overview.current_games)} Spiele).
      </p>

      <p :if={@overview.current_patch == nil} class="text-sm text-slate-500">
        Noch keine Meta-Daten – der Crawler sammelt Silber/Gold-Spiele.
      </p>
      <p
        :if={@overview.current_patch && @overview.previous_patch == nil}
        id="dashboard-patch-single"
        class="text-sm text-slate-500"
      >
        Bisher nur Daten aus Patch {@overview.current_patch} – kein Vorpatch zum Vergleichen.
      </p>
      <p
        :if={@overview.previous_patch && @overview.champions == []}
        class="text-sm text-slate-500"
      >
        Für deine Champions gibt es noch keine Meta-Daten.
      </p>

      <ul :if={@overview.previous_patch && @overview.champions != []} class="space-y-2">
        <li
          :for={diff <- @overview.champions}
          id={"dashboard-patch-#{diff.champion}"}
          class="flex items-center gap-3 rounded-lg bg-slate-950/60 px-3 py-2"
        >
          <img
            src={DDragon.champion_icon_url(@version, diff.champion)}
            alt=""
            class="h-8 w-8 shrink-0 rounded-lg bg-slate-800"
          />
          <div class="min-w-0 flex-1">
            <.link
              navigate={detail_link(diff)}
              class="font-medium text-slate-100 hover:text-emerald-300"
            >
              {Map.get(@overview.names, diff.champion, diff.champion)}
            </.link>
            <span class="text-xs text-slate-500">{MetaComponents.role_label(diff.role)}</span>
            <p class="text-xs tabular-nums text-slate-400">
              <span :if={diff.current}>{pct(diff.current.win_rate)}</span>
              <span :if={diff.previous}>(vorher {pct(diff.previous.win_rate)})</span>
              <span
                :if={new_core?(diff)}
                id={"dashboard-patch-core-#{diff.champion}"}
                class="ml-1 whitespace-nowrap rounded-full bg-sky-950/60 px-1.5 py-0.5 text-[10px] font-medium text-sky-300"
              >
                neuer Kern-Build
              </span>
            </p>
          </div>
          <.trend_badge diff={diff} id={"dashboard-patch-trend-#{diff.champion}"} />
        </li>
      </ul>

      <p :if={@overview.previous_patch} class="mt-2 text-xs text-slate-500">
        Silber + Gold · ▲/▼ nur bei deutlicher Änderung (95 %), sonst „≈“.
      </p>
    </DashboardComponents.tile>
    """
  end

  defp tile_title(%Overview{current_patch: nil}), do: "Patch-Änderungen"
  defp tile_title(%Overview{current_patch: c, previous_patch: nil}), do: "Patch #{c}"

  defp tile_title(%Overview{current_patch: c, previous_patch: p}),
    do: "Patch #{c} vs. #{p} für deine Champions"

  defp detail_link(diff),
    do: MetaComponents.detail_path(diff.champion, diff.role, %{}) <> "#meta-patch-diff"

  defp new_core?(%ChampionDiff{builds: builds}),
    do: Enum.any?(builds, &match?(%BuildShift{kind: :core, changed?: true}, &1))

  attr :diff, ChampionDiff, required: true
  attr :id, :string, default: nil

  defp trend_badge(assigns) do
    ~H"""
    <span
      id={@id}
      data-trend={@diff.trend}
      title={trend_title(@diff)}
      class={[
        "whitespace-nowrap rounded-full px-2 py-0.5 text-xs tabular-nums",
        trend_class(@diff.trend)
      ]}
    >
      {trend_text(@diff)}
    </span>
    """
  end

  defp trend_text(%ChampionDiff{trend: :up, win_rate_delta: d}), do: "▲ #{signed(d)}"
  defp trend_text(%ChampionDiff{trend: :down, win_rate_delta: d}), do: "▼ #{signed(d)}"
  defp trend_text(%ChampionDiff{trend: :steady, win_rate_delta: d}), do: "≈ #{signed(d)}"
  defp trend_text(%ChampionDiff{}), do: "zu wenige Daten"

  defp trend_title(%ChampionDiff{trend: :too_few}),
    do: "Mindestens #{PatchCore.min_games()} Spiele je Patch nötig"

  defp trend_title(%ChampionDiff{trend: :steady}),
    do: "Änderung kleiner als die Unsicherheit beider Patches"

  defp trend_title(_diff), do: "Deutliche Änderung (95 %)"

  defp trend_class(:up), do: "bg-emerald-500/15 text-emerald-300"
  defp trend_class(:down), do: "bg-rose-500/15 text-rose-300"
  defp trend_class(:steady), do: "bg-slate-700/60 text-slate-300"
  defp trend_class(_), do: "bg-slate-800 text-slate-500"

  # ---------------------------------------------------------------------------
  # Abschnitt (Meta-Champion-Seite)
  # ---------------------------------------------------------------------------

  attr :diff, :any, required: true, doc: "`PatchDiff.ChampionDiff` oder `nil`"
  attr :new_patch?, :boolean, default: false
  attr :static, :map, required: true, doc: "Data-Dragon-Daten wie in `MetaBoard.champion/2`"
  attr :label, :string, required: true

  @doc "Abschnitt „Änderung zum Vorpatch“ mit Winrate/Pick/KDA, Builds und Matchups."
  def patch_section(assigns) do
    ~H"""
    <.section_card id="meta-patch-diff" title="Änderung zum Vorpatch">
      <:subtitle>
        <%= if @diff && @diff.previous_patch do %>
          Patch {@diff.current_patch} vs. {@diff.previous_patch} · Silber + Gold · {MetaComponents.role_label(
            @diff.role
          )}
        <% else %>
          Silber + Gold
        <% end %>
      </:subtitle>

      <p
        :if={@new_patch?}
        id="meta-patch-new"
        class="mb-3 rounded-lg bg-amber-950/40 px-3 py-2 text-xs text-amber-300"
      >
        Neuer Patch – noch wenige Daten.
      </p>

      <p :if={@diff == nil} id="meta-patch-none" class="text-sm text-slate-400">
        Für {@label} gibt es in den letzten beiden Patches keine Meta-Daten.
      </p>
      <p
        :if={@diff && @diff.status == :only_one_patch}
        id="meta-patch-single"
        class="text-sm text-slate-400"
      >
        Bisher nur Daten aus Patch {@diff.current_patch} – kein Vorpatch zum Vergleichen.
      </p>

      <div :if={@diff && @diff.status != :only_one_patch} class="space-y-5">
        <div class="overflow-x-auto">
          <table id="meta-patch-stats" class="w-full text-sm tabular-nums">
            <thead class="text-left text-xs text-slate-500">
              <tr>
                <th class="py-1 pr-4 font-normal"></th>
                <th class="py-1 pr-4 font-normal">Patch {@diff.current_patch}</th>
                <th class="py-1 pr-4 font-normal">Patch {@diff.previous_patch}</th>
                <th class="py-1 font-normal">Änderung</th>
              </tr>
            </thead>
            <tbody class="text-slate-200">
              <tr id="meta-patch-win-rate">
                <td class="py-1 pr-4 text-slate-400">Winrate</td>
                <td class="py-1 pr-4"><.side_rate side={@diff.current} /></td>
                <td class="py-1 pr-4"><.side_rate side={@diff.previous} /></td>
                <td class="py-1"><.trend_badge diff={@diff} id="meta-patch-trend" /></td>
              </tr>
              <tr id="meta-patch-pick-rate">
                <td class="py-1 pr-4 text-slate-400">Pick-Rate</td>
                <td class="py-1 pr-4">{pct(@diff.current && @diff.current.pick_rate)}</td>
                <td class="py-1 pr-4">{pct(@diff.previous && @diff.previous.pick_rate)}</td>
                <td class="py-1">{points(@diff.pick_rate_delta)}</td>
              </tr>
              <tr id="meta-patch-kda">
                <td class="py-1 pr-4 text-slate-400">KDA</td>
                <td class="py-1 pr-4">{kda(@diff.current && @diff.current.kda)}</td>
                <td class="py-1 pr-4">{kda(@diff.previous && @diff.previous.kda)}</td>
                <td class="py-1">{signed_kda(@diff.kda_delta)}</td>
              </tr>
              <tr>
                <td class="py-1 pr-4 text-slate-400">Spiele</td>
                <td class="py-1 pr-4">{MetaComponents.int(@diff.current && @diff.current.games)}</td>
                <td class="py-1 pr-4">
                  {MetaComponents.int(@diff.previous && @diff.previous.games)}
                </td>
                <td class="py-1"></td>
              </tr>
            </tbody>
          </table>
          <p class="mt-1 text-xs text-slate-500">
            In Klammern: 95-%-Bereich der Winrate. ▲/▼ erst ab {PatchCore.min_games()} Spielen je Patch
            und wenn der Abstand größer ist als die Unsicherheit beider Werte.
          </p>
        </div>

        <div>
          <h3 class="text-xs font-semibold uppercase tracking-wider text-slate-500">Builds</h3>
          <ul id="meta-patch-builds" class="mt-2 space-y-2">
            <li
              :for={shift <- @diff.builds}
              id={"meta-patch-build-#{shift.kind}"}
              class="rounded-lg bg-slate-950/60 px-3 py-2 text-sm"
            >
              <div class="flex flex-wrap items-center gap-2">
                <span class="w-24 text-slate-400">{kind_label(shift.kind)}</span>
                <span
                  :if={shift.changed?}
                  class="rounded-full bg-sky-950/60 px-1.5 py-0.5 text-[10px] font-medium text-sky-300"
                >
                  neu beliebt
                </span>
                <span :if={!shift.enough?} class="text-xs text-slate-500">
                  zu wenige Daten (ab {PatchCore.min_build_games()} Spielen je Patch)
                </span>
                <span :if={shift.enough? && !shift.changed?} class="text-xs text-slate-500">
                  unverändert
                </span>
              </div>
              <div class="mt-1 grid gap-1 sm:grid-cols-2">
                <.build_pick label="Jetzt" pick={shift.current} kind={shift.kind} static={@static} />
                <.build_pick
                  label="Vorher"
                  pick={shift.previous}
                  kind={shift.kind}
                  static={@static}
                  now={shift.changed? && shift.previous_now}
                />
              </div>
            </li>
          </ul>
        </div>

        <div>
          <h3 class="text-xs font-semibold uppercase tracking-wider text-slate-500">
            Matchups mit der stärksten Veränderung
          </h3>
          <p
            :if={@diff.matchups == []}
            id="meta-patch-matchups-none"
            class="mt-2 text-sm text-slate-500"
          >
            Zu wenige Daten – kein Lane-Duell mit je {PatchCore.min_matchup_games()} Spielen in beiden Patches.
          </p>
          <ul :if={@diff.matchups != []} id="meta-patch-matchups" class="mt-2 space-y-1">
            <li
              :for={m <- @diff.matchups}
              id={"meta-patch-matchup-#{m.opponent}"}
              class="flex items-center gap-3 rounded-lg bg-slate-950/60 px-3 py-2 text-sm tabular-nums"
            >
              <img
                src={DDragon.champion_icon_url(@static.version, m.opponent)}
                alt=""
                class="h-7 w-7 rounded bg-slate-800"
              />
              <span class="flex-1 text-slate-100">gegen {m.opponent}</span>
              <span class="text-slate-300">
                {pct(m.current.win_rate)}
                <span class="text-xs text-slate-500">({m.current.games})</span>
                ← {pct(m.previous.win_rate)}
                <span class="text-xs text-slate-500">({m.previous.games})</span>
              </span>
              <span class={[
                "w-20 text-right",
                delta_class(m.delta, m.significant?)
              ]}>
                {points(m.delta)}{if m.significant?, do: "", else: " ≈"}
              </span>
            </li>
          </ul>
        </div>
      </div>
    </.section_card>
    """
  end

  attr :side, :any, required: true

  defp side_rate(assigns) do
    ~H"""
    <span :if={@side} class={MetaComponents.win_rate_class(@side.win_rate)}>
      {pct(@side.win_rate)}
    </span>
    <span :if={@side && @side.interval} class="text-xs text-slate-500">
      ({interval(@side.interval)})
    </span>
    <span :if={!@side} class="text-slate-500">keine Spiele</span>
    """
  end

  attr :label, :string, required: true
  attr :pick, :any, required: true
  attr :kind, :atom, required: true
  attr :static, :map, required: true
  attr :now, :any, default: nil

  defp build_pick(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-2 text-xs text-slate-400">
      <span class="w-12">{@label}</span>
      <%= if @pick do %>
        <span class="flex items-center gap-1">
          <img
            :for={{src, alt} <- icons(@kind, @pick.key, @static)}
            src={src}
            alt={alt}
            title={alt}
            class="h-6 w-6 rounded border border-slate-700 bg-slate-950"
            loading="lazy"
          />
        </span>
        <span class="tabular-nums">
          {pct(@pick.share)} · WR {pct(@pick.win_rate)} ({@pick.games})
        </span>
        <span :if={@now} class="tabular-nums text-slate-500">
          · jetzt {pct(@now.share)}
        </span>
      <% else %>
        <span>–</span>
      <% end %>
    </div>
    """
  end

  defp kind_label(:core), do: "Item-Kern"
  defp kind_label(:first_item), do: "Erstes Item"
  defp kind_label(:keystone), do: "Keystone"

  defp icons(:core, ids, static), do: Enum.flat_map(ids, &icons(:first_item, &1, static))

  defp icons(:first_item, id, static) do
    name =
      case Map.get(static.items || %{}, id) do
        %{name: name} -> name
        _ -> "Item #{id}"
      end

    [{DDragon.item_icon_url(static.version, id), name}]
  end

  defp icons(:keystone, id, static) do
    case Map.get(static.runes || %{}, id) do
      %{icon: icon, name: name} when is_binary(icon) -> [{"#{@cdn}/img/#{icon}", name}]
      _ -> []
    end
  end

  defp interval({lo, hi}), do: "#{num(lo)}–#{num(hi)} %"

  defp points(nil), do: "–"
  defp points(value) when value > 0, do: "+#{num(value / 1)} Pkt."
  defp points(value), do: "#{num(value / 1)} Pkt."

  defp kda(nil), do: "–"
  defp kda(value), do: value |> :erlang.float_to_binary(decimals: 2) |> String.replace(".", ",")

  defp signed_kda(nil), do: "–"
  defp signed_kda(value) when value > 0, do: "+" <> kda(value)
  defp signed_kda(value), do: kda(value)

  defp signed(nil), do: "–"
  defp signed(value) when value > 0, do: "+#{num(value / 1)}"
  defp signed(value), do: num(value / 1)

  defp delta_class(_delta, false), do: "text-slate-400"
  defp delta_class(delta, true) when delta > 0, do: "text-emerald-400"
  defp delta_class(_delta, true), do: "text-rose-400"
end
