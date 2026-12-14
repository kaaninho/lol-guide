defmodule ElixirLolCodeWeb.LaneComponents do
  @moduledoc """
  Darstellung der Lane-Phase (`LaneDetails.Analysis`): SVG-Liniendiagramm der
  Ø-Diff-Kurven, Tode pro Minute und eine SVG-Minikarte mit Tod-Positionen.

  Reine Funktionskomponenten: nur Geometrie, Formatierung und Layout.
  """
  use Phoenix.Component

  # Ab so vielen Spielen pro Minute gilt ein Kurvenpunkt als verlässlich (wie im Core).
  @reliable_games 5

  # Summoner's Rift: Koordinaten 0..~15000, y wächst nach oben.
  @map_size 15_000

  @metrics [{"gold", "Gold"}, {"cs", "CS"}, {"xp", "XP"}]

  @doc "Umschaltbare Kennzahlen als `{Wert, Label}`."
  def metrics, do: @metrics

  # -- Diff-Kurve --------------------------------------------------------------

  @chart %{width: 640, height: 260, left: 48, right: 12, top: 12, bottom: 30}
  @min_scale %{"gold" => 200, "cs" => 5, "xp" => 200}

  attr :points, :list, required: true, doc: "15 Punkte `%{minute, avg, games}`"
  attr :metric, :string, required: true

  def diff_chart(assigns) do
    scale = scale(assigns.points, Map.get(@min_scale, assigns.metric, 1))
    plotted = for %{avg: avg} = p <- assigns.points, is_number(avg), do: p

    assigns =
      assign(assigns,
        c: @chart,
        scale: scale,
        plotted: plotted,
        line: Enum.map_join(plotted, " ", &"#{x(&1.minute)},#{y(&1.avg, scale)}"),
        zero_y: y(0, scale),
        label: metric_label(assigns.metric)
      )

    ~H"""
    <svg
      id="lane-chart"
      viewBox={"0 0 #{@c.width} #{@c.height}"}
      class="h-auto w-full"
      role="img"
      aria-label={"Ø #{@label}-Differenz pro Minute"}
    >
      <line
        x1={@c.left}
        x2={@c.width - @c.right}
        y1={@zero_y}
        y2={@zero_y}
        class="stroke-slate-600"
        stroke-dasharray="4 4"
      />
      <text
        x={@c.left - 6}
        y={y(@scale, @scale) + 4}
        text-anchor="end"
        class="fill-slate-500 text-[11px]"
      >
        {signed(@scale)}
      </text>
      <text x={@c.left - 6} y={@zero_y + 4} text-anchor="end" class="fill-slate-500 text-[11px]">
        0
      </text>
      <text
        x={@c.left - 6}
        y={y(-@scale, @scale) + 4}
        text-anchor="end"
        class="fill-slate-500 text-[11px]"
      >
        {signed(-@scale)}
      </text>
      <text
        :for={m <- [1, 5, 10, 15]}
        x={x(m)}
        y={@c.height - 8}
        text-anchor="middle"
        class="fill-slate-500 text-[11px]"
      >
        {m}'
      </text>
      <polyline
        :if={length(@plotted) > 1}
        points={@line}
        fill="none"
        class="stroke-emerald-400"
        stroke-width="2.5"
        stroke-linejoin="round"
      />
      <circle
        :for={p <- @plotted}
        cx={x(p.minute)}
        cy={y(p.avg, @scale)}
        r="4"
        class={[
          if(p.avg >= 0, do: "fill-emerald-400", else: "fill-rose-400"),
          p.games < reliable_games() && "opacity-40"
        ]}
      >
        <title>Minute {p.minute}: {signed(p.avg)} {@label} ({p.games} Spiele)</title>
      </circle>
    </svg>
    <p :if={@plotted == []} class="text-sm text-slate-500">Keine Timeline-Daten für diese Auswahl.</p>
    """
  end

  defp scale(points, minimum) do
    max_abs =
      points
      |> Enum.map(& &1.avg)
      |> Enum.filter(&is_number/1)
      |> Enum.map(&abs/1)
      |> Enum.max(fn -> 0 end)

    nice(max(max_abs, minimum))
  end

  # Nächster "runder" Wert ≥ value (1, 2, 5 × 10^n).
  defp nice(value) do
    magnitude = :math.pow(10, floor(:math.log10(value)))

    [1, 2, 5, 10]
    |> Enum.map(&(&1 * magnitude))
    |> Enum.find(&(&1 >= value))
    |> round()
  end

  defp x(minute) do
    plot_w = @chart.width - @chart.left - @chart.right
    Float.round(@chart.left + (minute - 1) / 14 * plot_w, 1)
  end

  defp y(value, scale) do
    plot_h = @chart.height - @chart.top - @chart.bottom
    Float.round(@chart.top + (scale - value) / (2 * scale) * plot_h, 1)
  end

  defp reliable_games, do: @reliable_games

  # -- Tode pro Minute ------------------------------------------------------------

  attr :buckets, :list, required: true

  def deaths_by_minute(assigns) do
    assigns =
      assign(assigns, :max, assigns.buckets |> Enum.map(& &1.deaths) |> Enum.max(fn -> 0 end))

    ~H"""
    <div id="lane-deaths-by-minute" class="flex h-28 items-end gap-1">
      <div
        :for={b <- @buckets}
        class="flex flex-1 flex-col items-center gap-1"
        title={"Minute #{b.minute}–#{b.minute + 1}: #{b.deaths} Tode"}
      >
        <span class="text-[10px] text-slate-400">{if b.deaths > 0, do: b.deaths}</span>
        <div
          class="w-full rounded-t bg-rose-500/70"
          style={"height: #{bar_height(b.deaths, @max)}px"}
        />
        <span class="text-[10px] text-slate-500">{b.minute}</span>
      </div>
    </div>
    """
  end

  defp bar_height(_deaths, 0), do: 0
  defp bar_height(deaths, max), do: round(deaths / max * 72)

  # -- Minikarte ----------------------------------------------------------------------

  attr :deaths, :list, required: true
  attr :map_url, :string, required: true
  attr :names, :map, default: %{}

  def death_map(assigns) do
    assigns =
      assign(assigns,
        size: @map_size,
        placed: Enum.filter(assigns.deaths, &(is_integer(&1.x) and is_integer(&1.y)))
      )

    ~H"""
    <svg
      id="lane-map"
      viewBox={"0 0 #{@size} #{@size}"}
      class="aspect-square h-auto w-full max-w-sm rounded-xl bg-slate-950"
      role="img"
      aria-label="Minikarte mit deinen Toden vor 15:00"
    >
      <image href={@map_url} x="0" y="0" width={@size} height={@size} opacity="0.75" />
      <circle
        :for={d <- @placed}
        cx={d.x}
        cy={@size - d.y}
        r="200"
        class={[
          "stroke-slate-950",
          if(d.participants >= 2, do: "fill-rose-500", else: "fill-amber-300")
        ]}
        stroke-width="50"
        data-gank={to_string(d.participants >= 2)}
      >
        <title>{death_title(d, @names)}</title>
      </circle>
    </svg>
    """
  end

  defp death_title(death, names) do
    killer =
      case death.killer_champion do
        nil -> "Turm/Vasallen"
        id -> ElixirLolCode.Champions.display_name(names, id)
      end

    "#{clock(death.at_ms)} – #{killer} (#{death.participants} Beteiligte)"
  end

  defp clock(ms) do
    seconds = div(ms, 1000)

    "#{div(seconds, 60)}:#{seconds |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  # -- Formatierung -----------------------------------------------------------------

  @doc "Label einer Kennzahl."
  def metric_label(metric) do
    Enum.find_value(@metrics, String.upcase(metric), fn {value, label} ->
      if value == metric, do: label
    end)
  end

  @doc "Zahl mit Vorzeichen, deutsches Komma, ganze Zahlen ohne Nachkommastelle."
  def signed(value) when is_number(value) and value > 0, do: "+" <> number(value)
  def signed(value) when is_number(value), do: number(value)
  def signed(_), do: "–"

  @doc "Zahl mit deutschem Komma (1 Nachkommastelle, ganze Zahlen ohne)."
  def number(nil), do: "–"
  def number(value) when is_integer(value), do: Integer.to_string(value)

  def number(value) when is_float(value) do
    rounded = Float.round(value, 1)

    if rounded == trunc(rounded),
      do: Integer.to_string(trunc(rounded)),
      else: rounded |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")
  end
end
