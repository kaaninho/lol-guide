defmodule ElixirLolCodeWeb.RankHistoryComponents do
  @moduledoc """
  Darstellung des LP-/Rangverlaufs (`ElixirLolCode.RankHistory.Chart`) als
  server-gerendertes SVG-Liniendiagramm – ohne JS-Chart-Bibliothek.

  Reine Funktionskomponenten: bekommen das fertige Chart-Modell aus dem Core und
  rechnen nur Pixel-Koordinaten und Beschriftungen aus.
  """
  use Phoenix.Component

  alias ElixirLolCode.RankHistory.{Chart, Snapshot}

  @width 640
  @height 260
  @pad_left 96
  @pad_right 14
  @pad_top 20
  @pad_bottom 26

  @queues [solo_duo: "Solo/Duo", flex: "Flex"]

  attr :id, :string, default: "rank-history"
  attr :chart, Chart, required: true
  attr :queue, :atom, required: true
  attr :target, :any, default: nil

  @doc "Abschnitt „Rangverlauf“ mit Queue-Umschalter, Kopfzeile und Diagramm."
  def rank_history(assigns) do
    assigns = assign(assigns, :queues, @queues)

    ~H"""
    <section id={@id} class="space-y-3 rounded-2xl border border-slate-800 bg-slate-900/70 p-4">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">Rangverlauf</h2>
        <div class="flex rounded-lg bg-slate-950/60 p-0.5 text-xs" role="tablist">
          <button
            :for={{queue, label} <- @queues}
            id={"#{@id}-#{queue}"}
            type="button"
            role="tab"
            aria-selected={to_string(queue == @queue)}
            phx-click="select_queue"
            phx-value-queue={queue}
            phx-target={@target}
            class={[
              "rounded-md px-3 py-1 font-medium",
              if(queue == @queue,
                do: "bg-slate-700 text-slate-100",
                else: "text-slate-400 hover:text-slate-200"
              )
            ]}
          >
            {label}
          </button>
        </div>
      </div>

      <div :if={@chart.current} id={"#{@id}-summary"} class="flex flex-wrap items-baseline gap-x-3">
        <span class="text-lg font-semibold text-slate-100">{rank_label(@chart.current)}</span>
        <span
          :if={@chart.enough_data?}
          class={["text-sm font-medium", delta_class(@chart.delta_lp)]}
        >
          {signed(@chart.delta_lp)} LP seit {date(@chart.x_min)}
        </span>
      </div>

      <p
        :if={!@chart.enough_data?}
        id={"#{@id}-empty"}
        class="rounded-xl border border-dashed border-slate-700 p-4 text-center text-sm text-slate-400"
      >
        Verlauf wird ab jetzt aufgezeichnet.
      </p>

      <.rank_chart :if={@chart.enough_data?} id={"#{@id}-chart"} chart={@chart} />
    </section>
    """
  end

  attr :id, :string, required: true
  attr :chart, Chart, required: true

  @doc "SVG-Liniendiagramm: Achse mit Tier-/Divisionsgrenzen, Linie, Punkte und Marker."
  def rank_chart(assigns) do
    chart = assigns.chart

    assigns =
      assign(assigns,
        width: @width,
        height: @height,
        left: @pad_left,
        right: @width - @pad_right,
        top: @pad_top,
        bottom: @height - @pad_bottom,
        ticks: Enum.map(chart.ticks, &Map.put(&1, :y, y_pos(chart, &1.score))),
        points:
          Enum.map(
            chart.points,
            &Map.merge(&1, %{x: x_pos(chart, &1.at), y: y_pos(chart, &1.score)})
          ),
        patches:
          for(%{kind: :patch} = m <- chart.markers, do: Map.put(m, :x, x_pos(chart, m.at))),
        streaks:
          for(
            %{kind: kind} = m <- chart.markers,
            kind in [:win_streak, :loss_streak],
            do: Map.merge(m, streak_box(chart, m))
          )
      )

    ~H"""
    <figure class="space-y-2">
      <svg
        id={@id}
        viewBox={"0 0 #{@width} #{@height}"}
        class="h-auto w-full"
        role="img"
        aria-label="LP-Verlauf"
      >
        <g :for={tick <- @ticks} class="rank-tick">
          <line
            x1={@left}
            x2={@right}
            y1={tick.y}
            y2={tick.y}
            stroke={if tick.major, do: "#475569", else: "#1e293b"}
            stroke-dasharray={if tick.major, do: nil, else: "3 3"}
          />
          <text
            x={@left - 8}
            y={tick.y + 4}
            text-anchor="end"
            font-size="11"
            fill={if tick.major, do: "#cbd5e1", else: "#64748b"}
          >
            {tick_label(tick)}
          </text>
        </g>

        <g :for={streak <- @streaks} class={"rank-marker rank-marker-#{streak.kind}"}>
          <title>{streak_title(streak)}</title>
          <rect
            x={streak.x1}
            y={@top}
            width={streak.width}
            height={@bottom - @top}
            fill={if streak.kind == :win_streak, do: "#10b981", else: "#f43f5e"}
            fill-opacity="0.12"
          />
          <rect
            x={streak.x1}
            y={@bottom - 4}
            width={streak.width}
            height="4"
            fill={if streak.kind == :win_streak, do: "#10b981", else: "#f43f5e"}
          />
        </g>

        <g :for={patch <- @patches} class="rank-marker rank-marker-patch">
          <title>Patch {patch.patch} (ab {date_time(patch.at)})</title>
          <rect
            x={patch.x - 5}
            y={@top - 14}
            width="10"
            height={@bottom - @top + 14}
            fill="transparent"
          />
          <line
            x1={patch.x}
            x2={patch.x}
            y1={@top}
            y2={@bottom}
            stroke="#a78bfa"
            stroke-dasharray="4 3"
          />
          <text x={patch.x} y={@top - 6} text-anchor="middle" font-size="10" fill="#a78bfa">
            {patch.patch}
          </text>
        </g>

        <polyline
          points={Enum.map_join(@points, " ", &"#{&1.x},#{&1.y}")}
          fill="none"
          stroke="#38bdf8"
          stroke-width="2"
          stroke-linejoin="round"
        />
        <g :for={point <- @points} class="rank-point">
          <title>{point_title(point.snapshot)}</title>
          <circle cx={point.x} cy={point.y} r="3.5" fill="#0f172a" stroke="#38bdf8" stroke-width="2" />
        </g>

        <text x={@left} y={@height - 8} font-size="11" fill="#64748b">{date(@chart.x_min)}</text>
        <text x={@right} y={@height - 8} text-anchor="end" font-size="11" fill="#64748b">
          {date(@chart.x_max)}
        </text>
      </svg>
      <figcaption class="flex flex-wrap gap-x-4 gap-y-1 text-xs text-slate-500">
        <span><span class="text-sky-400">━</span> LP</span>
        <span><span class="text-violet-400">┆</span> Patchwechsel</span>
        <span><span class="text-emerald-500">■</span> Siegesserie</span>
        <span><span class="text-rose-500">■</span> Niederlagenserie</span>
      </figcaption>
    </figure>
    """
  end

  # -- Koordinaten -------------------------------------------------------------

  defp x_pos(%Chart{x_min: x_min, x_max: x_max}, at) do
    span = max(DateTime.diff(x_max, x_min, :second), 1)
    offset = at |> DateTime.diff(x_min, :second) |> max(0) |> min(span)
    round1(@pad_left + offset / span * (@width - @pad_left - @pad_right))
  end

  defp y_pos(%Chart{y_min: y_min, y_max: y_max}, score) do
    span = max(y_max - y_min, 1)
    round1(@pad_top + (y_max - score) / span * (@height - @pad_top - @pad_bottom))
  end

  # Serien beginnen ggf. vor der ersten Aufnahme → auf die Zeichenfläche begrenzen.
  defp streak_box(chart, %{from: from, to: to}) do
    x1 = x_pos(chart, from)
    x2 = x_pos(chart, to)
    %{x1: x1, width: max(round1(x2 - x1), 3)}
  end

  defp round1(value), do: Float.round(value / 1, 1)

  # -- Beschriftungen ----------------------------------------------------------

  @doc false
  def tick_label(%{tier: "MASTER", lp: 0}), do: "Master"
  def tick_label(%{tier: "MASTER", lp: lp}), do: "Master +#{lp}"
  def tick_label(%{tier: tier, rank: rank}), do: "#{tier_label(tier)} #{rank}"

  @doc false
  def rank_label(%Snapshot{tier: tier, rank: nil, league_points: lp}),
    do: "#{tier_label(tier)} · #{lp} LP"

  def rank_label(%Snapshot{tier: tier, rank: rank, league_points: lp}),
    do: "#{tier_label(tier)} #{rank} · #{lp} LP"

  defp point_title(%Snapshot{} = s),
    do: "#{rank_label(s)} · #{s.wins}S #{s.losses}N · #{date_time(s.recorded_at)}"

  defp streak_title(%{kind: kind, count: count, from: from, to: to}) do
    what = if kind == :win_streak, do: "Siege", else: "Niederlagen"
    "#{count} #{what} in Folge (#{date_time(from)} – #{date_time(to)})"
  end

  defp tier_label(tier), do: String.capitalize(tier)

  defp signed(n) when n > 0, do: "+#{n}"
  defp signed(n), do: to_string(n)

  defp delta_class(n) when n > 0, do: "text-emerald-400"
  defp delta_class(n) when n < 0, do: "text-rose-400"
  defp delta_class(_), do: "text-slate-400"

  defp date(nil), do: ""
  defp date(%DateTime{} = dt), do: Calendar.strftime(dt, "%d.%m.%Y")

  defp date_time(%DateTime{} = dt), do: Calendar.strftime(dt, "%d.%m.%Y %H:%M") <> " UTC"
end
