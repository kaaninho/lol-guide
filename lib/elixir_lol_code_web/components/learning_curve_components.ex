defmodule ElixirLolCodeWeb.LearningCurveComponents do
  @moduledoc """
  Darstellung der Lernkurve pro Champion (`Insights.LearningCurve`) im Reiter „Champions“.

  Reine Funktionskomponenten: bekommen die fertige Auswertung und rechnen nichts Fachliches aus,
  nur Formatierung, Layout und Diagramm-Koordinaten.
  """
  use Phoenix.Component

  import ElixirLolCodeWeb.InsightsComponents, only: [rows_table: 1, pct: 1, num: 1, signed: 1]

  alias ElixirLolCode.Insights.LearningCurve
  alias ElixirLolCode.Insights.LearningCurve.Champion
  alias Phoenix.LiveView.JS

  @champion_limit 10

  @width 600
  @height 180
  @pad_left 36
  @pad_right 12
  @pad_top 12
  @pad_bottom 24

  @status_labels %{
    too_few: "Wenig Daten",
    learning: "Lernphase",
    settled: "Eingespielt",
    plateau: "Plateau"
  }

  attr :curve, LearningCurve, required: true
  attr :champions, :list, required: true, doc: "sichtbare Champions (nach Filtern)"
  attr :hidden, :integer, default: 0, doc: "wegen Mindestanzahl Spiele ausgeblendete Champions"
  attr :expanded, :boolean, default: false, doc: "alle Champions zeigen"

  @doc """
  Gesamtaussage (neue Champions vs. Gewohnheitspicks) und pro Champion eine aufklappbare
  Lernkurve. Zeigt zunächst #{@champion_limit} Champions, Knopf „weitere anzeigen“ wie bei
  den Tabellen (Event `toggle_rows`, `table` = `learning-curve-list`).
  """
  def learning_curve(assigns) do
    total = length(assigns.champions)
    limited? = total > @champion_limit

    assigns =
      assign(assigns,
        total: total,
        limit: @champion_limit,
        limited?: limited?,
        shown:
          if(limited? and not assigns.expanded,
            do: Enum.take(assigns.champions, @champion_limit),
            else: assigns.champions
          )
      )

    ~H"""
    <div class="space-y-4">
      <.compare curve={@curve} />

      <p :if={@champions == []} id="learning-curve-empty" class="text-sm text-slate-500">
        Keine Champions mit genug Spielen für diese Filter.
      </p>

      <ul :if={@champions != []} id="learning-curve-list" class="space-y-2">
        <li :for={champion <- @shown}>
          <.champion_curve champion={champion} baseline={@curve.baseline_win_rate} />
        </li>
      </ul>

      <div
        :if={@limited? or @hidden > 0}
        class="flex flex-wrap items-center justify-between gap-2 text-xs text-slate-500"
      >
        <button
          :if={@limited?}
          type="button"
          id="learning-curve-list-toggle"
          phx-click="toggle_rows"
          phx-value-table="learning-curve-list"
          class="rounded-lg border border-slate-700 px-3 py-1 font-medium text-slate-300 hover:border-emerald-500 hover:text-emerald-300"
        >
          {if @expanded, do: "Weniger anzeigen", else: "+#{@total - @limit} weitere anzeigen"}
        </button>
        <p :if={@hidden > 0} id="learning-curve-list-hidden">
          {@hidden} {if @hidden == 1, do: "Champion", else: "Champions"} mit weniger Spielen ausgeblendet
        </p>
      </div>
    </div>
    """
  end

  attr :curve, LearningCurve, required: true

  defp compare(assigns) do
    assigns = assign(assigns, :cmp, assigns.curve.new_vs_habit)

    ~H"""
    <div
      id="learning-curve-compare"
      class="rounded-xl border border-slate-800 bg-slate-950/50 p-3 text-sm"
    >
      <p class="text-xs font-semibold uppercase tracking-wider text-slate-500">
        Neue Champions vs. Gewohnheitspicks
      </p>
      <p class={["mt-1", tone_class(@cmp.tone)]}>{@cmp.text}</p>
      <p
        :if={@cmp.new && @cmp.habit}
        class="mt-2 flex flex-wrap gap-x-4 gap-y-1 text-xs text-slate-400"
      >
        <span>
          {@cmp.new.label}: <span class="tabular-nums text-slate-200">{pct(@cmp.new.win_rate)}</span>
          ({@cmp.new.games} Spiele, vorsichtig {pct(@cmp.new.confidence)})
        </span>
        <span>
          {@cmp.habit.label}:
          <span class="tabular-nums text-slate-200">{pct(@cmp.habit.win_rate)}</span>
          ({@cmp.habit.games} Spiele, vorsichtig {pct(@cmp.habit.confidence)})
        </span>
        <span :if={@curve.baseline_win_rate}>
          Gesamtschnitt: <span class="tabular-nums">{pct(@curve.baseline_win_rate)}</span>
        </span>
      </p>
    </div>
    """
  end

  attr :champion, Champion, required: true
  attr :baseline, :any, default: nil

  @doc "Ein Champion: Kopf mit Einschätzung, aufgeklappt Diagramm und Tabelle der Stufen."
  def champion_curve(assigns) do
    assigns = assign(assigns, :id, "learning-curve-#{dom_id(assigns.champion.key)}")

    ~H"""
    <details
      id={@id}
      phx-mounted={JS.ignore_attributes("open")}
      data-status={@champion.assessment.status}
      class="group/curve rounded-xl border border-slate-800 bg-slate-950/50 p-3"
    >
      <summary class="flex cursor-pointer list-none flex-wrap items-center gap-x-3 gap-y-1">
        <span
          class="text-slate-500 transition-transform group-open/curve:rotate-90"
          aria-hidden="true"
        >
          ▶
        </span>
        <span class="font-semibold text-slate-100">{@champion.label}</span>
        <span class="text-xs text-slate-400">
          <span class="tabular-nums text-slate-200">{@champion.overall.games}</span>
          Spiele · <span class="tabular-nums">{pct(@champion.overall.win_rate)}</span>
        </span>
        <span class={[
          "rounded-full px-2 py-0.5 text-[10px] font-medium",
          status_class(@champion.assessment.status)
        ]}>
          {status_label(@champion.assessment.status)}
        </span>
        <span id={"#{@id}-text"} class={["w-full text-sm", tone_class(@champion.assessment.tone)]}>
          {@champion.assessment.text}
        </span>
      </summary>
      <div class="mt-4 space-y-4">
        <.curve_chart id={"#{@id}-chart"} points={@champion.points} baseline={@baseline} />
        <.rows_table
          id={"#{@id}-table"}
          rows={@champion.buckets}
          label="Erfahrung"
        >
          <:col :let={row} label="KDA">{num(row.metrics[:kda])}</:col>
          <:col :let={row} label="CS/min">{num(row.metrics[:cs_per_min])}</:col>
          <:col :let={row} label="Tode">{num(row.metrics[:avg_deaths])}</:col>
          <:col :let={row} label="Gold@15">{signed(row.metrics[:avg_gold_diff_at_15])}</:col>
          <:col :let={row} label="CS@10">{signed(row.metrics[:avg_cs_diff_at_10])}</:col>
        </.rows_table>
      </div>
    </details>
    """
  end

  attr :id, :string, required: true
  attr :points, :list, required: true
  attr :baseline, :any, default: nil

  @doc """
  SVG-Liniendiagramm: gleitende Winrate über die Spielnummer, 50 %- und Gesamtschnitt-Linie,
  Siege/Niederlagen als Striche oben/unten.
  """
  def curve_chart(assigns) do
    points = assigns.points
    curve = Enum.filter(points, &is_number(&1.moving_win_rate))

    if length(curve) < 2 do
      ~H"""
      <p id={"#{@id}-empty"} class="text-sm text-slate-500">
        Die Kurve erscheint ab {LearningCurve.window() + 1} Spielen.
      </p>
      """
    else
      {x_min, x_max} = points |> Enum.map(& &1.n) |> Enum.min_max()
      x = &x_pos(&1, x_min, x_max)

      assigns =
        assign(assigns,
          width: @width,
          height: @height,
          left: @pad_left,
          right: @width - @pad_right,
          top: @pad_top,
          bottom: @height - @pad_bottom,
          x_min: x_min,
          x_max: x_max,
          games: Enum.map(points, &Map.put(&1, :x, x.(&1.n))),
          line: Enum.map(curve, &Map.merge(&1, %{x: x.(&1.n), y: y_pos(&1.moving_win_rate)})),
          grid: Enum.map([0, 50, 100], &{&1, y_pos(&1)}),
          baseline_y: assigns.baseline && y_pos(assigns.baseline)
        )

      ~H"""
      <figure class="space-y-2">
        <svg
          id={@id}
          viewBox={"0 0 #{@width} #{@height}"}
          class="h-auto w-full"
          role="img"
          aria-label="Gleitende Winrate nach Spielnummer"
        >
          <g :for={{value, y} <- @grid}>
            <line
              x1={@left}
              x2={@right}
              y1={y}
              y2={y}
              stroke={if value == 50, do: "#475569", else: "#1e293b"}
              stroke-dasharray={if value == 50, do: "4 3"}
            />
            <text x={@left - 6} y={y + 4} text-anchor="end" font-size="11" fill="#64748b">
              {value} %
            </text>
          </g>

          <g :if={@baseline_y} class="curve-baseline">
            <title>Dein Gesamtschnitt: {pct(@baseline)}</title>
            <line
              x1={@left}
              x2={@right}
              y1={@baseline_y}
              y2={@baseline_y}
              stroke="#f59e0b"
              stroke-dasharray="2 3"
            />
          </g>

          <g :for={game <- @games} class="curve-game">
            <title>Spiel {game.n}: {if game.win, do: "Sieg", else: "Niederlage"}</title>
            <rect
              x={game.x - 1}
              y={if game.win, do: @top - 8, else: @bottom + 2}
              width="2"
              height="6"
              fill={if game.win, do: "#10b981", else: "#f43f5e"}
            />
          </g>

          <polyline
            points={Enum.map_join(@line, " ", &"#{&1.x},#{&1.y}")}
            fill="none"
            stroke="#38bdf8"
            stroke-width="2"
            stroke-linejoin="round"
          />
          <g :for={point <- @line} class="curve-point">
            <title>Spiel {point.n}: gleitende Winrate {pct(point.moving_win_rate)}</title>
            <circle
              cx={point.x}
              cy={point.y}
              r="2.5"
              fill="#0f172a"
              stroke="#38bdf8"
              stroke-width="1.5"
            />
          </g>

          <text x={@left} y={@height - 4} font-size="11" fill="#64748b">Spiel {@x_min}</text>
          <text x={@right} y={@height - 4} text-anchor="end" font-size="11" fill="#64748b">
            Spiel {@x_max}
          </text>
        </svg>
        <figcaption class="flex flex-wrap gap-x-4 gap-y-1 text-xs text-slate-500">
          <span>
            <span class="text-sky-400">━</span> Gleitende Winrate ({LearningCurve.window()} Spiele)
          </span>
          <span :if={@baseline_y}>
            <span class="text-amber-500">┄</span> Dein Gesamtschnitt ({pct(@baseline)})
          </span>
          <span><span class="text-emerald-500">▮</span>
          Sieg / <span class="text-rose-500">▮</span>
          Niederlage</span>
        </figcaption>
      </figure>
      """
    end
  end

  # -- Koordinaten & Formatierung ----------------------------------------------

  defp x_pos(n, x_min, x_max) do
    span = max(x_max - x_min, 1)
    Float.round(@pad_left + (n - x_min) / span * (@width - @pad_left - @pad_right), 1)
  end

  defp y_pos(rate) do
    rate = rate |> max(0) |> min(100)
    Float.round(@pad_top + (100 - rate) / 100 * (@height - @pad_top - @pad_bottom), 1)
  end

  defp dom_id(key) when is_binary(key),
    do: key |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-")

  defp dom_id(_key), do: "unbekannt"

  defp status_label(status), do: Map.get(@status_labels, status, "")

  defp status_class(:settled), do: "bg-emerald-900/60 text-emerald-300"
  defp status_class(:plateau), do: "bg-amber-900/50 text-amber-300"
  defp status_class(:learning), do: "bg-sky-900/50 text-sky-300"
  defp status_class(_), do: "bg-slate-800 text-slate-400"

  defp tone_class(:positive), do: "text-emerald-300"
  defp tone_class(:negative), do: "text-rose-300"
  defp tone_class(_), do: "text-slate-300"
end
