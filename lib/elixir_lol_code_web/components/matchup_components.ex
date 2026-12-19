defmodule ElixirLolCodeWeb.MatchupComponents do
  @moduledoc """
  Darstellung der Matchup-Karte im Live-Spiel (`Matchups.Card`): Bilanzen, Lane-Diffs @10/@15,
  Tode vor 15:00, was im Matchup gewinnt (Runen, Zauber, Items) und Tipps.

  Reine Funktionskomponenten: bekommen die fertige Karte und die statischen Daten
  (`%{version, items, runes, spells}`) und rechnen nichts Fachliches aus.
  """
  use Phoenix.Component

  import ElixirLolCodeWeb.InsightsComponents,
    only: [low_sample_badge: 1, num: 1, pct: 1, signed: 1]

  import ElixirLolCodeWeb.MetaComponents, only: [meta_source: 1, meta_vs_own: 1]

  alias ElixirLolCodeWeb.DDragon

  @cdn "https://ddragon.leagueoflegends.com/cdn"

  attr :opponents, :list, required: true
  attr :selected, :string, default: nil
  attr :version, :string, required: true
  attr :target, :any, default: nil

  @doc "Auswahl des Gegner-Champions (Klick); der vermutete Lane-Gegner ist markiert."
  def opponent_picker(assigns) do
    ~H"""
    <div id="matchup-opponents" class="flex flex-wrap items-center gap-2">
      <span class="text-xs text-slate-500">Gegner:</span>
      <button
        :for={o <- @opponents}
        id={"matchup-opponent-#{o.champion_id}"}
        type="button"
        phx-click="select_opponent"
        phx-value-opponent={o.champion_id}
        phx-target={@target}
        aria-pressed={to_string(o.champion_id == @selected)}
        title={
          if o.likely?, do: "#{o.champion_name} (wahrscheinlicher Lane-Gegner)", else: o.champion_name
        }
        class={[
          "flex items-center gap-1.5 rounded-lg border px-2 py-1 text-xs transition",
          if(o.champion_id == @selected,
            do: "border-amber-500/70 bg-amber-950/40 text-amber-200",
            else: "border-slate-700 bg-slate-950/40 text-slate-300 hover:border-slate-500"
          )
        ]}
      >
        <img
          src={DDragon.champion_icon_url(@version, o.champion_id)}
          alt={o.champion_name}
          class="h-6 w-6 rounded bg-slate-800"
        />
        {o.champion_name}<span :if={o.likely?} class="text-amber-400">★</span>
      </button>
    </div>
    """
  end

  attr :card, :map, required: true
  attr :static, :map, required: true

  @doc "Inhalt der Matchup-Karte."
  def matchup_body(assigns) do
    ~H"""
    <div id="matchup-body" class="space-y-5">
      <.sample_note card={@card} />

      <div class="grid gap-3 sm:grid-cols-3">
        <.record_tile
          id="matchup-record"
          title={"#{@card.champion_label} vs. #{@card.opponent_label}"}
          record={@card.record}
          highlight
        />
        <.record_tile
          id="matchup-champion-record"
          title={"#{@card.champion_label} gesamt"}
          record={@card.champion_record}
        />
        <.record_tile
          id="matchup-opponent-record"
          title={"Gegen #{@card.opponent_label} (alle Champions)"}
          record={@card.opponent_record}
        />
      </div>

      <.meta_block :if={@card.meta} meta={@card.meta} />

      <p :if={@card.scope == :none} id="matchup-no-data" class="text-sm text-slate-500">
        Mit {@card.champion_label} hast du noch keine gespeicherten Solo/Duo-Spiele.
      </p>

      <div :if={@card.scope != :none} class="space-y-5">
        <p class="text-xs text-slate-500">
          Basis für Lane, Tode, Builds und Tipps: {scope_label(@card)} ({@card.scope_games} {games_word(
            @card.scope_games
          )}).
        </p>

        <div class="grid gap-5 lg:grid-cols-2">
          <.lane_table lane={@card.lane} />
          <.deaths_block deaths={@card.deaths} />
        </div>

        <.build_block build={@card.build} static={@static} />

        <div :if={@card.tips != []} id="matchup-tips">
          <h3 class="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-400">Tipps</h3>
          <ul class="space-y-1.5 text-sm text-slate-200">
            <li :for={tip <- @card.tips} class="matchup-tip flex gap-2">
              <span class="text-amber-400">›</span> <span>{tip.text}</span>
            </li>
          </ul>
        </div>
      </div>
    </div>
    """
  end

  attr :meta, :map, required: true

  defp meta_block(assigns) do
    ~H"""
    <div id="matchup-meta" class="rounded-xl border border-sky-900/50 bg-sky-950/20 px-4 py-3">
      <div class="flex flex-wrap items-baseline justify-between gap-2">
        <h3 class="text-xs font-semibold uppercase tracking-wider text-sky-300">
          Meta vs. du
        </h3>
        <.meta_source source={@meta.view.source} id="matchup-meta-source" />
      </div>

      <dl class="mt-2 space-y-1.5 text-sm">
        <div class="flex flex-wrap justify-between gap-x-3">
          <dt class="text-slate-400">Winrate</dt>
          <dd id="matchup-meta-win-rate">
            <.meta_vs_own blended={@meta.win_rate} />
            <span :if={@meta.win_rate.own && @meta.win_rate.meta} class="ml-2 text-xs text-slate-400">
              → gemischt {pct(@meta.win_rate.value)}
            </span>
          </dd>
        </div>
        <div
          :for={{metric, at, label, kind} <- lane_rows()}
          :if={@meta[metric][at].meta}
          class="flex flex-wrap justify-between gap-x-3"
          id={"matchup-meta-#{metric}-#{at}"}
        >
          <dt class="text-slate-400">{label}</dt>
          <dd><.meta_vs_own blended={@meta[metric][at]} kind={kind} /></dd>
        </div>
      </dl>

      <p :if={@meta.tip} id="matchup-meta-tip" class="mt-2 flex gap-2 text-sm text-sky-100">
        <span class="text-sky-400">›</span> <span>{@meta.tip}</span>
      </p>
    </div>
    """
  end

  defp lane_rows do
    [
      {:gold, :at_10, "Ø Gold-Diff @10", :diff},
      {:gold, :at_15, "Ø Gold-Diff @15", :diff},
      {:cs, :at_10, "Ø CS-Diff @10", :diff1},
      {:cs, :at_15, "Ø CS-Diff @15", :diff1}
    ]
  end

  attr :card, :map, required: true

  defp sample_note(%{card: %{sample: :none}} = assigns) do
    ~H"""
    <div id="matchup-empty" class="rounded-xl border border-slate-700 bg-slate-950/50 px-4 py-3">
      <p class="font-semibold text-slate-100">Dieses Matchup hast du noch nie gespielt.</p>
      <p :if={@card.scope == :champion} class="mt-1 text-sm text-slate-400">
        Unten siehst du deine Werte mit {@card.champion_label} gegen alle Gegner.
      </p>
    </div>
    """
  end

  defp sample_note(%{card: %{sample: :small}} = assigns) do
    ~H"""
    <p
      id="matchup-small-sample"
      class="rounded-xl border border-amber-900/60 bg-amber-950/30 px-4 py-2 text-sm text-amber-200"
    >
      Nur {@card.record.games} {games_word(@card.record.games)} in diesem Matchup – die Werte sind
      wenig aussagekräftig. Ab {@card.min_games} Spielen wird es belastbarer.
    </p>
    """
  end

  defp sample_note(assigns), do: ~H""

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :record, :map, required: true
  attr :highlight, :boolean, default: false

  defp record_tile(assigns) do
    ~H"""
    <div
      id={@id}
      class={[
        "rounded-xl px-4 py-3",
        if(@highlight,
          do: "bg-amber-950/30 ring-1 ring-amber-800/50",
          else: "bg-slate-950/40"
        )
      ]}
    >
      <p class="truncate text-xs text-slate-400" title={@title}>{@title}</p>
      <p :if={@record.games == 0} class="mt-1 text-sm text-slate-600">keine Spiele</p>
      <div :if={@record.games > 0} class="mt-1 flex items-baseline gap-2">
        <span class={["text-xl font-bold tabular-nums", win_rate_class(@record.win_rate)]}>
          {pct(@record.win_rate)}
        </span>
        <span class="text-sm tabular-nums text-slate-300">
          {@record.wins}S {@record.losses}N
        </span>
        <span class="text-xs text-slate-500">
          ({@record.games} {games_word(@record.games)})
        </span>
      </div>
    </div>
    """
  end

  attr :lane, :map, required: true

  defp lane_table(assigns) do
    ~H"""
    <div id="matchup-lane">
      <h3 class="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-400">
        Lane-Phase <span class="normal-case text-slate-500">(Ø du minus Gegner)</span>
      </h3>
      <p :if={@lane.games == 0} class="text-sm text-slate-500">Keine Timeline-Daten.</p>
      <table :if={@lane.games > 0} class="w-full text-left text-sm">
        <thead class="text-xs uppercase text-slate-500">
          <tr class="border-b border-slate-800">
            <th class="py-1.5 pr-3 font-medium"></th>
            <th class="px-2 py-1.5 text-right font-medium">Min. 10</th>
            <th class="px-2 py-1.5 text-right font-medium">Min. 15</th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={{metric, label} <- [gold: "Gold", cs: "CS", xp: "XP"]}
            id={"matchup-lane-#{metric}"}
            class="border-b border-slate-800/60 last:border-0"
          >
            <td class="py-1.5 pr-3 text-slate-300">{label}</td>
            <td class={["px-2 py-1.5 text-right tabular-nums", diff_class(@lane[metric].at_10)]}>
              {diff(metric, @lane[metric].at_10)}
            </td>
            <td class={["px-2 py-1.5 text-right tabular-nums", diff_class(@lane[metric].at_15)]}>
              {diff(metric, @lane[metric].at_15)}
            </td>
          </tr>
        </tbody>
      </table>
      <p :if={@lane.games > 0} class="mt-1 text-xs text-slate-500">
        aus {@lane.games} {games_word(@lane.games)} mit Timeline
      </p>
    </div>
    """
  end

  attr :deaths, :map, required: true

  defp deaths_block(assigns) do
    ~H"""
    <div id="matchup-deaths">
      <h3 class="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-400">
        Wann und wie du stirbst <span class="normal-case text-slate-500">(vor 15:00)</span>
      </h3>
      <dl class="space-y-1.5 text-sm">
        <div class="flex justify-between gap-3">
          <dt class="text-slate-400">Ø Tode vor 15:00</dt>
          <dd id="matchup-avg-deaths" class="tabular-nums text-slate-100">
            {num(@deaths.avg_before_15)}
          </dd>
        </div>
        <div class="flex justify-between gap-3">
          <dt class="text-slate-400">Gank-Anteil (≥ 2 Gegner)</dt>
          <dd id="matchup-gank-share" class="tabular-nums text-slate-100">
            {pct(@deaths.gank_share)}
          </dd>
        </div>
        <div class="flex justify-between gap-3">
          <dt class="text-slate-400">Häufigste Todesminuten</dt>
          <dd id="matchup-death-minutes" class="text-right text-slate-100">
            <span :if={@deaths.top_minutes == []} class="text-slate-500">keine Tode</span>
            <span :for={m <- @deaths.top_minutes} class="ml-2 inline-block tabular-nums">
              {m.minute}:00–{m.minute}:59 <span class="text-slate-500">({m.deaths}×)</span>
            </span>
          </dd>
        </div>
      </dl>
      <p class="mt-1 text-xs text-slate-500">
        Todesminuten und Ganks aus {@deaths.lane_games} {games_word(@deaths.lane_games)} mit Lane-Details
      </p>
    </div>
    """
  end

  attr :build, :map, required: true
  attr :static, :map, required: true

  defp build_block(assigns) do
    ~H"""
    <div id="matchup-build">
      <h3 class="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-400">
        Was gewinnt
      </h3>
      <p :if={@build.games == 0} class="text-sm text-slate-500">Noch keine Builds abgeleitet.</p>
      <div :if={@build.games > 0} class="grid gap-x-6 gap-y-3 sm:grid-cols-2">
        <.build_rows
          id="matchup-keystones"
          title="Keystone"
          kind={:keystone}
          rows={@build.keystones}
          static={@static}
        />
        <.build_rows
          id="matchup-spells"
          title="Beschwörerzauber"
          kind={:spells}
          rows={@build.summoner_spells}
          static={@static}
        />
        <.build_rows
          id="matchup-first-items"
          title="Erstes Item"
          kind={:item}
          rows={@build.first_items}
          static={@static}
        />
        <.build_rows
          id="matchup-item-cores"
          title="Item-Kern"
          kind={:item_core}
          rows={@build.item_cores}
          static={@static}
        />
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :kind, :atom, required: true
  attr :rows, :list, required: true
  attr :static, :map, required: true

  defp build_rows(assigns) do
    ~H"""
    <div id={@id}>
      <p class="mb-1 text-xs text-slate-500">{@title}</p>
      <p :if={@rows == []} class="text-sm text-slate-600">keine Daten</p>
      <ul class="space-y-1">
        <li
          :for={row <- @rows}
          class={["flex flex-wrap items-center gap-2 text-sm", row.low_sample && "opacity-70"]}
          data-low-sample={to_string(row.low_sample)}
        >
          <span class="flex shrink-0 items-center gap-1">
            <img
              :for={{src, alt} <- icons(@kind, row.key, @static)}
              src={src}
              alt={alt}
              title={alt}
              class="h-6 w-6 rounded border border-slate-700 bg-slate-950"
              loading="lazy"
            />
          </span>
          <span class="text-slate-200">{row.label}</span>
          <span class={["tabular-nums", win_rate_class(row.win_rate)]}>{pct(row.win_rate)}</span>
          <span class="text-xs tabular-nums text-slate-500">
            ({row.games} {games_word(row.games)})
          </span>
          <.low_sample_badge :if={row.low_sample} />
        </li>
      </ul>
    </div>
    """
  end

  # -- Helfer -----------------------------------------------------------------

  defp icons(:item_core, ids, static), do: Enum.flat_map(ids, &icons(:item, &1, static))

  defp icons(:item, id, static) do
    name =
      case Map.get(static.items, id) do
        %{name: name} -> name
        _ -> "Item #{id}"
      end

    [{DDragon.item_icon_url(static.version, id), name}]
  end

  defp icons(:keystone, id, static) do
    case Map.get(static.runes, id) do
      %{icon: icon, name: name} when is_binary(icon) -> [{"#{@cdn}/img/#{icon}", name}]
      _ -> []
    end
  end

  defp icons(:spells, ids, static) do
    for id <- ids, %{image: image, name: name} <- [Map.get(static.spells, id)] do
      {"#{@cdn}/#{static.version}/img/spell/#{image}", name}
    end
  end

  defp scope_label(%{scope: :matchup} = card),
    do: "#{card.champion_label} gegen #{card.opponent_label}"

  defp scope_label(card), do: "#{card.champion_label} gegen alle Gegner"

  defp games_word(1), do: "Spiel"
  defp games_word(_), do: "Spiele"

  # Gold und XP ganzzahlig, CS mit einer Nachkommastelle.
  defp diff(_metric, nil), do: "–"
  defp diff(:cs, value), do: signed(value)
  defp diff(_metric, value), do: signed(round(value))

  defp diff_class(value) when is_number(value) and value > 0, do: "text-emerald-400"
  defp diff_class(value) when is_number(value) and value < 0, do: "text-rose-400"
  defp diff_class(_), do: "text-slate-400"

  defp win_rate_class(rate) when is_number(rate) and rate >= 55, do: "text-emerald-400"
  defp win_rate_class(rate) when is_number(rate) and rate >= 45, do: "text-slate-100"
  defp win_rate_class(rate) when is_number(rate), do: "text-rose-400"
  defp win_rate_class(_), do: "text-slate-400"
end
