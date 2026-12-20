defmodule ElixirLolCodeWeb.PoolPlannerComponents do
  @moduledoc """
  Darstellung des Pool-Planers (`PoolPlanner.Plan`) im Reiter „Pool“ der Erkenntnisse:
  Kombinations-Karten (nur Pool / mit einem neuen Champion), Lern-Vorschläge, Hinweise bei
  dünnen Daten und die Matrix „Wer deckt wen ab“.

  Reine Funktionskomponenten: rechnen nichts Fachliches, nur Formatierung und Layout.
  """
  use Phoenix.Component

  alias ElixirLolCode.PoolPlanner.{Candidate, Cell, Combo, Core, Plan}
  alias ElixirLolCodeWeb.DDragon

  @role_labels %{
    "TOP" => "Top",
    "JUNGLE" => "Jungle",
    "MIDDLE" => "Mid",
    "BOTTOM" => "Bot",
    "UTILITY" => "Support"
  }

  # Neue Kandidaten in der Matrix (die Pool-Champions stehen immer drin).
  @matrix_new 5

  attr :plan, Plan, required: true
  attr :names, :map, default: %{}
  attr :version, :string, required: true

  @doc "Reiter „Pool“: Kombis, Lern-Vorschläge und Matrix."
  def pool_planner(%{plan: %Plan{role: nil}} = assigns) do
    ~H"""
    <p id="pool-empty" class="rounded-2xl border border-slate-800 bg-slate-900/70 p-6 text-slate-400">
      Keine Rolle mit eigenen Spielen – wähle oben eine Rolle.
    </p>
    """
  end

  def pool_planner(%{plan: %Plan{opponents: []}} = assigns) do
    ~H"""
    <p
      id="pool-empty"
      data-role={@plan.role}
      class="rounded-2xl border border-slate-800 bg-slate-900/70 p-6 text-slate-400"
    >
      Keine Gegner-Daten für {role_label(@plan.role)} – weder eigene Spiele noch Meta-Daten.
    </p>
    """
  end

  def pool_planner(assigns) do
    assigns =
      assign(assigns,
        pool: Enum.filter(assigns.plan.candidates, &(&1.kind == :pool)),
        matrix:
          Enum.filter(assigns.plan.candidates, &(&1.kind == :pool)) ++
            (assigns.plan.candidates |> Enum.filter(&(&1.kind == :new)) |> Enum.take(@matrix_new))
      )

    ~H"""
    <div id="pool-planner" data-role={@plan.role} class="space-y-4">
      <section class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5">
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
          Pool-Planer · {role_label(@plan.role)}
          <span class="ml-1 font-normal normal-case text-slate-500">
            ({role_source(@plan.role_source)})
          </span>
        </h2>
        <p class="mt-1 text-xs text-slate-500">
          Welche 2–3 Champions decken zusammen die häufigsten {length(@plan.opponents)} Gegner ab?
          Abgedeckt = mindestens ein Champion der Kombi hat ≥ {round(@plan.threshold)} % (eigene Bilanz
          gemischt mit der Meta, wie im Pick-Helfer); Gegner gewichtet nach Häufigkeit (Meta-Pickrate
          gemischt mit deinen Begegnungen). Pool = ≥ 3 eigene Spiele in der Rolle.
        </p>
        <ul :if={@plan.hints != []} id="pool-hints" class="mt-3 space-y-1">
          <li
            :for={hint <- @plan.hints}
            class="rounded-lg border border-amber-900/60 bg-amber-950/30 px-3 py-1.5 text-xs text-amber-200"
          >
            {hint}
          </li>
        </ul>
      </section>

      <section id="pool-only" class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5">
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
          Nur aus deinem Pool
        </h2>
        <p :if={@pool == []} class="mt-3 text-sm text-slate-500">
          Noch kein Champion mit mindestens 3 Spielen in der Rolle.
        </p>
        <div :if={@pool != []} class="mt-4 grid gap-3 md:grid-cols-2">
          <.combo_list
            id="pool-combos-3"
            title="Trios"
            combos={@plan.pool_combos[3]}
            names={@names}
            version={@version}
            opponents={@plan.opponents}
          />
          <.combo_list
            id="pool-combos-2"
            title="Duos"
            combos={@plan.pool_combos[2]}
            names={@names}
            version={@version}
            opponents={@plan.opponents}
          />
        </div>
      </section>

      <section id="pool-new" class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5">
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
          Mit einem neuen Champion
        </h2>
        <p class="mt-1 text-xs text-slate-500">
          Genau ein Champion, den du weniger als 3-mal in der Rolle gespielt hast – welcher schließt die größte Lücke?
        </p>
        <ul :if={@plan.learn != []} id="pool-learn" class="mt-3 space-y-2">
          <li
            :for={combo <- @plan.learn}
            data-champion={combo.new}
            class="flex items-center gap-3 rounded-xl border border-emerald-900/50 bg-emerald-950/20 p-2"
          >
            <img
              src={DDragon.champion_icon_url(@version, combo.new)}
              alt=""
              class="h-8 w-8 shrink-0 rounded-lg bg-slate-800"
            />
            <span class="text-sm text-emerald-200">{Core.learn_text(combo, @names)}</span>
          </li>
        </ul>
        <p :if={@plan.learn == []} id="pool-learn-none" class="mt-3 text-sm text-slate-500">
          Kein neuer Champion verbessert die Abdeckung deines Pools.
        </p>
        <div class="mt-4 grid gap-3 md:grid-cols-2">
          <.combo_list
            id="new-combos-3"
            title="Trios mit Neuem"
            combos={@plan.new_combos[3]}
            names={@names}
            version={@version}
            opponents={@plan.opponents}
          />
          <.combo_list
            id="new-combos-2"
            title="Duos mit Neuem"
            combos={@plan.new_combos[2]}
            names={@names}
            version={@version}
            opponents={@plan.opponents}
          />
        </div>
      </section>

      <section id="pool-matrix" class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5">
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
          Wer deckt wen ab
        </h2>
        <p class="mt-1 text-xs text-slate-500">
          Score je Champion gegen Gegner (grün ≥ {round(@plan.threshold)} %, – = keine Daten); Spalten nach Häufigkeit.
        </p>
        <div class="mt-3 overflow-x-auto">
          <table class="text-xs">
            <thead>
              <tr>
                <th class="sticky left-0 bg-slate-900 pr-2 text-left font-normal text-slate-500">
                  Champion
                </th>
                <th
                  :for={o <- @plan.opponents}
                  data-opponent={o.champion}
                  class="px-0.5 pb-1 font-normal"
                  title={"#{name(@names, o.champion)} · Häufigkeit #{pct1(o.weight * 100)}"}
                >
                  <img
                    src={DDragon.champion_icon_url(@version, o.champion)}
                    alt={name(@names, o.champion)}
                    class="mx-auto h-6 w-6 rounded bg-slate-800"
                  />
                </th>
              </tr>
            </thead>
            <tbody>
              <tr :for={c <- @matrix} data-champion={c.champion} data-kind={c.kind}>
                <th class="sticky left-0 whitespace-nowrap bg-slate-900 pr-2 text-left font-normal">
                  <span class={if c.kind == :new, do: "text-sky-300", else: "text-slate-200"}>
                    {name(@names, c.champion)}
                  </span>
                  <span :if={c.kind == :new} class="text-[10px] uppercase text-sky-400">neu</span>
                  <span class="ml-1 tabular-nums text-slate-500">{round(c.coverage)} %</span>
                </th>
                <td
                  :for={o <- @plan.opponents}
                  class={[
                    "px-0.5 py-0.5 text-center tabular-nums",
                    cell_class(cell(c, o), @plan.threshold)
                  ]}
                  title={cell_title(cell(c, o), @names)}
                >
                  {cell_value(cell(c, o))}
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :combos, :list, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true
  attr :opponents, :list, required: true

  defp combo_list(assigns) do
    ~H"""
    <div id={@id}>
      <h3 class="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-500">{@title}</h3>
      <p :if={@combos == []} class="text-sm text-slate-500">Keine Kombination möglich.</p>
      <ol class="space-y-2">
        <li :for={{combo, index} <- Enum.with_index(@combos, 1)}>
          <.combo_card
            id={"#{@id}-#{index}"}
            combo={combo}
            names={@names}
            version={@version}
            opponents={@opponents}
          />
        </li>
      </ol>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :combo, Combo, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true
  attr :opponents, :list, required: true

  @doc "Karte einer Kombination: Icons, Abdeckung, Ø bester Pick, Lücken."
  def combo_card(assigns) do
    ~H"""
    <div
      id={@id}
      data-champions={Enum.join(@combo.champions, ",")}
      data-coverage={@combo.coverage}
      class="rounded-xl border border-slate-800 bg-slate-950/50 p-3"
    >
      <div class="flex items-center justify-between gap-3">
        <div class="flex items-center gap-1.5">
          <span
            :for={champion <- @combo.champions}
            class="relative"
            title={name(@names, champion) <> if(champion == @combo.new, do: " (neu)", else: "")}
          >
            <img
              src={DDragon.champion_icon_url(@version, champion)}
              alt={name(@names, champion)}
              class={[
                "h-9 w-9 rounded-lg bg-slate-800",
                champion == @combo.new && "ring-2 ring-sky-400"
              ]}
            />
          </span>
        </div>
        <div class="text-right">
          <p class={["text-lg font-semibold tabular-nums", coverage_class(@combo.coverage)]}>
            {round(@combo.coverage)} %
          </p>
          <p class="text-xs text-slate-500">
            abgedeckt · Ø {if @combo.average, do: pct1(@combo.average), else: "–"}
          </p>
        </div>
      </div>
      <p class="mt-1 truncate text-xs text-slate-400">
        {Enum.map_join(@combo.champions, " + ", &name(@names, &1))}
      </p>
      <div :if={@combo.gaps != []} class="mt-2 flex flex-wrap items-center gap-1">
        <span class="text-xs text-rose-300">Lücken:</span>
        <img
          :for={gap <- @combo.gaps}
          src={DDragon.champion_icon_url(@version, gap)}
          alt={name(@names, gap)}
          title={gap_title(gap, @opponents, @names)}
          data-gap={gap}
          class="h-6 w-6 rounded bg-slate-800 opacity-80 ring-1 ring-rose-500/60"
        />
      </div>
      <p :if={@combo.gaps == []} class="mt-2 text-xs text-emerald-300">Keine Lücken.</p>
    </div>
    """
  end

  defp cell(%Candidate{cells: cells}, opponent),
    do: Map.get(cells, String.downcase(opponent.champion))

  defp cell_value(%Cell{score: score}) when is_number(score), do: round(score)
  defp cell_value(_cell), do: "–"

  defp cell_class(%Cell{score: score}, threshold) when is_number(score) do
    cond do
      score >= threshold + 5 -> "bg-emerald-600/50 text-emerald-100"
      score >= threshold -> "bg-emerald-900/50 text-emerald-200"
      score >= threshold - 5 -> "bg-slate-800/60 text-slate-300"
      true -> "bg-rose-950/60 text-rose-300"
    end
  end

  defp cell_class(_cell, _threshold), do: "text-slate-600"

  defp cell_title(%Cell{} = cell, names) do
    own = if cell.own_games > 0, do: "du #{cell.own_wins}/#{cell.own_games - cell.own_wins}"

    meta =
      if is_number(cell.meta_win_rate),
        do: "Meta #{pct1(cell.meta_win_rate)} aus #{cell.meta_games}"

    detail = [own, meta] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")
    head = "#{name(names, cell.champion)} gegen #{name(names, cell.opponent)}"

    case cell.score do
      nil -> head <> ": keine Daten"
      score -> "#{head}: #{pct1(score)}" <> if(detail == "", do: "", else: " (#{detail})")
    end
  end

  defp cell_title(_cell, _names), do: "keine Daten"

  defp gap_title(gap, opponents, names) do
    case Enum.find(opponents, &(String.downcase(&1.champion) == String.downcase(gap))) do
      nil -> name(names, gap)
      o -> "#{name(names, gap)} – Häufigkeit #{pct1(o.weight * 100)}, keiner ≥ Schwelle"
    end
  end

  defp coverage_class(coverage) when coverage >= 70, do: "text-emerald-400"
  defp coverage_class(coverage) when coverage >= 50, do: "text-slate-100"
  defp coverage_class(_coverage), do: "text-rose-400"

  defp role_label(role), do: Map.get(@role_labels, role, role)

  defp role_source(:chosen), do: "Rolle aus dem Filter"
  defp role_source(:main_role), do: "deine Hauptrolle"
  defp role_source(_), do: "–"

  defp name(names, id), do: Map.get(names, id) || ElixirLolCode.Champions.Core.humanize(id)

  defp pct1(value),
    do:
      (value
       |> Float.round(1)
       |> :erlang.float_to_binary(decimals: 1)
       |> String.replace(".", ",")) <> " %"
end
