defmodule ElixirLolCodeWeb.DeathsComponents do
  @moduledoc """
  Darstellung der Todes-Analyse (`Deaths.Analysis` bzw. klassifizierte Tode eines Spiels):
  Muster-Sätze, Verteilungen, Heatmap (SVG über dem Data-Dragon-Kartenbild) und die kleine
  Karte für die Spielauswertung.

  Reine Funktionskomponenten: nur Geometrie, Formatierung und Layout.
  """
  use Phoenix.Component

  alias ElixirLolCode.Champions
  alias ElixirLolCode.Deaths
  alias ElixirLolCode.Deaths.Analysis
  alias ElixirLolCodeWeb.DDragon

  @doc "URL des Kartenbilds (Summoner's Rift, Data Dragon)."
  def map_url,
    do: "https://ddragon.leagueoflegends.com/cdn/#{DDragon.default_version()}/img/map/map11.png"

  # -- Reiter „Tode“ auf der Erkenntnis-Seite ---------------------------------------

  attr :analysis, Analysis, required: true

  @doc "Inhalt des Reiters „Tode“."
  def deaths_tab(assigns) do
    ~H"""
    <div id="deaths" class="space-y-4">
      <section
        id="death-patterns"
        class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5"
      >
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
          Wann und wo du stirbst
        </h2>
        <div class="mt-3 grid grid-cols-3 gap-2 text-center">
          <.stat label="Tode" value={@analysis.deaths_total} />
          <.stat label="Ø pro Spiel" value={decimal(@analysis.avg_per_game)} />
          <.stat label="Spiele mit Timeline" value={@analysis.games} />
        </div>
        <ul :if={@analysis.patterns != []} id="death-pattern-list" class="mt-4 space-y-2">
          <li
            :for={pattern <- @analysis.patterns}
            class="rounded-lg border border-rose-900/50 bg-rose-950/30 px-3 py-2 text-sm text-rose-100"
          >
            {pattern}
          </li>
        </ul>
        <p :if={@analysis.patterns == []} id="death-no-patterns" class="mt-4 text-sm text-slate-400">
          {Enum.map_join(@analysis.summary, " · ", & &1.text)}
        </p>
        <p :if={@analysis.games_without_timeline > 0} class="mt-3 text-xs text-slate-500">
          {games(@analysis.games_without_timeline)} ohne Timeline nicht berücksichtigt.
        </p>
      </section>

      <div :if={@analysis.deaths_total > 0} class="grid gap-4 lg:grid-cols-2">
        <section
          id="death-heatmap"
          class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5"
        >
          <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">Heatmap</h2>
          <p class="mt-1 text-xs text-slate-500">
            Aus Sicht der blauen Seite (eigene Basis unten links); Spiele auf der roten Seite sind gespiegelt.
            Punkte: rot = alleine, gelb = mit Mitspielern.
          </p>
          <.heatmap analysis={@analysis} />
        </section>

        <section
          id="death-distribution"
          class="space-y-4 rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5"
        >
          <.distribution id="death-by-phase" title="Nach Phase" buckets={@analysis.by_phase} />
          <.distribution id="death-by-area" title="Nach Kartenbereich" buckets={@analysis.by_area} />
          <.distribution
            id="death-by-situation"
            title="Mitspieler in der Nähe (2000 Einheiten)"
            buckets={@analysis.by_situation}
          />
          <.distribution
            id="death-by-trade"
            title="Kill oder Assist in den 15 s davor"
            buckets={@analysis.by_trade}
          />
        </section>
      </div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp stat(assigns) do
    ~H"""
    <div class="rounded-xl bg-slate-950/60 p-3">
      <p class="text-2xl font-bold tabular-nums text-slate-100">{@value}</p>
      <p class="text-xs text-slate-500">{@label}</p>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :buckets, :list, required: true

  defp distribution(assigns) do
    ~H"""
    <div id={@id}>
      <h3 class="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-500">{@title}</h3>
      <ul class="space-y-1">
        <li
          :for={b <- @buckets}
          class="grid grid-cols-[minmax(0,11rem)_1fr_4.5rem] items-center gap-2 text-sm"
          data-key={to_string(b.key)}
        >
          <span class="truncate text-slate-300">{b.label}</span>
          <span class="h-2 rounded bg-slate-800">
            <span class="block h-2 rounded bg-rose-400" style={"width: #{b.share}%"} />
          </span>
          <span class="text-right tabular-nums text-slate-400">
            {b.count} · {round(b.share)} %
          </span>
        </li>
      </ul>
    </div>
    """
  end

  attr :analysis, Analysis, required: true

  defp heatmap(assigns) do
    size = Deaths.map_max()
    cell = size / assigns.analysis.grid_size
    max = assigns.analysis.grid |> Enum.map(& &1.count) |> Enum.max(fn -> 1 end)

    assigns =
      assign(assigns,
        size: size,
        cell: cell,
        max: max,
        map_url: map_url()
      )

    ~H"""
    <svg
      id="death-heatmap-map"
      viewBox={"0 0 #{@size} #{@size}"}
      class="mt-3 aspect-square h-auto w-full max-w-md rounded-xl bg-slate-950"
      role="img"
      aria-label="Karte mit der Dichte deiner Tode"
    >
      <image href={@map_url} x="0" y="0" width={@size} height={@size} opacity="0.6" />
      <rect
        :for={c <- @analysis.grid}
        x={round(c.col * @cell)}
        y={round(@size - (c.row + 1) * @cell)}
        width={round(@cell)}
        height={round(@cell)}
        class="fill-rose-500"
        fill-opacity={Float.round(0.12 + 0.6 * c.count / @max, 2)}
        data-count={c.count}
      >
        <title>{c.count} {if c.count == 1, do: "Tod", else: "Tode"}</title>
      </rect>
      <circle
        :for={d <- @analysis.points}
        cx={d.nx}
        cy={@size - d.ny}
        r="90"
        class={if d.situation == :alone, do: "fill-rose-300", else: "fill-amber-300"}
        fill-opacity="0.8"
      />
    </svg>
    """
  end

  # -- Spielauswertung ------------------------------------------------------------

  attr :deaths, :list, required: true, doc: "klassifizierte Tode (`Deaths.game/2`)"
  attr :names, :map, default: %{}

  @doc "Kleine Karte mit den Toden eines Spiels (echte Positionen, nicht gespiegelt) + Liste."
  def game_deaths(assigns) do
    assigns =
      assign(assigns,
        size: Deaths.map_max(),
        map_url: map_url(),
        placed: Enum.filter(assigns.deaths, &is_integer(&1.x)),
        numbered: Enum.with_index(assigns.deaths, 1)
      )

    ~H"""
    <section
      id="review-deaths"
      class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5"
    >
      <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
        Deine Tode in diesem Spiel
      </h2>
      <p :if={@deaths == []} class="mt-3 text-sm text-emerald-300">Kein einziger Tod – stark!</p>
      <div :if={@deaths != []} class="mt-3 grid gap-4 sm:grid-cols-[minmax(0,16rem)_1fr]">
        <svg
          id="review-deaths-map"
          viewBox={"0 0 #{@size} #{@size}"}
          class="aspect-square h-auto w-full rounded-xl bg-slate-950"
          role="img"
          aria-label="Karte mit deinen Toden in diesem Spiel"
        >
          <image href={@map_url} x="0" y="0" width={@size} height={@size} opacity="0.75" />
          <g :for={{d, i} <- @numbered} :if={is_integer(d.x)}>
            <circle
              cx={d.x}
              cy={@size - d.y}
              r="380"
              class={if d.situation == :alone, do: "fill-rose-500", else: "fill-amber-400"}
              stroke="#020617"
              stroke-width="60"
            />
            <text
              x={d.x}
              y={@size - d.y + 160}
              text-anchor="middle"
              font-size="460"
              font-weight="700"
              fill="#020617"
            >
              {i}
            </text>
          </g>
        </svg>
        <ol id="review-deaths-list" class="space-y-1 text-sm">
          <li :for={{d, i} <- @numbered} class="flex gap-2 text-slate-300">
            <span class="w-5 shrink-0 text-right font-semibold tabular-nums text-slate-500">
              {i}.
            </span>
            <span>
              <span class="tabular-nums text-slate-100">{clock(d.at_ms)}</span>
              · {death_text(d, @names)}
            </span>
          </li>
        </ol>
      </div>
      <p :if={length(@placed) < length(@deaths)} class="mt-2 text-xs text-slate-500">
        Nicht jeder Tod hat eine Position in der Timeline.
      </p>
    </section>
    """
  end

  defp games(1), do: "1 Spiel"
  defp games(n), do: "#{n} Spiele"

  defp death_text(death, names) do
    [
      Deaths.area_label(death.area),
      Deaths.situation_label(death.situation),
      killer(death, names),
      death.traded && "mit Trade"
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" · ")
  end

  defp killer(%{killer_champion: nil}, _names), do: "Turm/Vasallen"

  defp killer(%{killer_champion: champion, enemies: enemies}, names) do
    name = Champions.display_name(names, champion)
    if enemies > 1, do: "#{name} + #{enemies - 1}", else: name
  end

  defp clock(ms) do
    seconds = div(ms, 1000)

    "#{div(seconds, 60)}:#{seconds |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  defp decimal(nil), do: "–"

  defp decimal(value),
    do: value |> Kernel./(1) |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")
end
