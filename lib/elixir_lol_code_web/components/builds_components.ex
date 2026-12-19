defmodule ElixirLolCodeWeb.BuildsComponents do
  @moduledoc """
  Darstellung der Build-Analyse (`Builds.Analysis`): Tabellen mit Data-Dragon-Icons.

  Reine Funktionskomponenten: bekommen fertige Rows und die statischen Daten
  (`%{version, items, runes, spells}`) und rechnen nichts Fachliches aus.
  """
  use Phoenix.Component

  import ElixirLolCodeWeb.InsightsComponents, only: [low_sample_badge: 1, pct: 1]
  import ElixirLolCodeWeb.MetaComponents, only: [meta_source: 1]

  alias ElixirLolCodeWeb.DDragon

  @cdn "https://ddragon.leagueoflegends.com/cdn"

  attr :rows, :list, required: true
  attr :id, :string, required: true
  attr :label, :string, required: true

  attr :kind, :atom,
    required: true,
    values: [:item_core, :item, :keystone, :rune_tree, :spells, :skills]

  attr :static, :map, required: true
  attr :empty, :string, default: "Noch keine Daten."

  attr :meta, :map,
    default: nil,
    doc: "Meta-Abschnitt aus `Builds.Core.meta_sections/2` (zusätzliche Spalte) oder `nil`"

  @doc """
  Tabelle einer Build-Auswertung: Icons + Name, Spiele, S/N, Winrate, vorsichtige Winrate
  und – mit `meta` – Winrate und Anteil derselben Wahl in der Meta (Silber/Gold).
  Zeilen mit `low_sample` werden abgeschwächt und markiert.
  """
  def build_table(assigns) do
    ~H"""
    <p :if={@rows == []} class="text-sm text-slate-500">{@empty}</p>
    <div :if={@rows != []} class="-mx-4 overflow-x-auto px-4 sm:mx-0 sm:px-0">
      <table id={@id} class="w-full min-w-[30rem] text-left text-sm">
        <thead class="text-xs uppercase tracking-wide text-slate-500">
          <tr class="border-b border-slate-800">
            <th class="py-2 pr-3 font-medium">{@label}</th>
            <th class="px-2 py-2 text-right font-medium">Spiele</th>
            <th class="px-2 py-2 text-right font-medium">S / N</th>
            <th class="px-2 py-2 text-right font-medium">Winrate</th>
            <th
              class="cursor-help px-2 py-2 text-right font-medium underline decoration-dotted"
              title={ElixirLolCodeWeb.InsightsComponents.confidence_help()}
            >
              Vorsichtig
            </th>
            <th
              :if={@meta}
              class="cursor-help px-2 py-2 text-right font-medium text-sky-400 underline decoration-dotted"
              title="Dieselbe Wahl in der Meta (Silber/Gold): Winrate · Anteil an allen Spielen"
            >
              Meta
            </th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={row <- @rows}
            class={["border-b border-slate-800/60 last:border-0", row.low_sample && "opacity-60"]}
            data-low-sample={to_string(row.low_sample)}
          >
            <td class="py-2 pr-3 text-slate-200">
              <div class="flex flex-wrap items-center gap-2">
                <.build_icons kind={@kind} key={row.key} static={@static} />
                <span>{row.label}</span>
                <.low_sample_badge :if={row.low_sample} />
              </div>
            </td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-300">{row.games}</td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-400">
              {row.wins} / {row.losses}
            </td>
            <td class={["px-2 py-2 text-right tabular-nums", win_rate_class(row.win_rate)]}>
              {pct(row.win_rate)}
            </td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-300">{pct(row.confidence)}</td>
            <td :if={@meta} class="meta-cell px-2 py-2 text-right tabular-nums text-sky-300">
              <.meta_cell row={@meta.by_key[row.key]} />
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :row, :map, default: nil

  defp meta_cell(%{row: nil} = assigns) do
    ~H"""
    <span class="text-slate-600">–</span>
    """
  end

  defp meta_cell(assigns) do
    ~H"""
    {pct(@row.win_rate)} <span class="text-slate-500">· {pct(@row.metrics.share)}</span>
    """
  end

  attr :id, :string, required: true
  attr :meta, :map, default: nil, doc: "Meta-Abschnitt aus `Builds.Core.meta_sections/2`"

  attr :kind, :atom,
    required: true,
    values: [:item_core, :item, :keystone, :rune_tree, :spells, :skills]

  attr :static, :map, required: true
  attr :opponent, :string, default: nil, doc: "Anzeigename des Gegners (bei `vs_opponent?`)"
  attr :limit, :integer, default: 3

  @doc "Die häufigsten Meta-Wahlen eines Abschnitts (Silber/Gold) mit Herkunft."
  def meta_list(assigns) do
    ~H"""
    <div
      :if={@meta && @meta.rows != []}
      id={@id}
      class="mt-3 rounded-lg border border-sky-900/40 bg-sky-950/20 p-3"
    >
      <p class="mb-2 text-xs font-semibold text-sky-300">
        Meta am häufigsten<span :if={@meta.vs_opponent? && @opponent}> gegen {@opponent}</span>
      </p>
      <ul class="space-y-1.5">
        <li
          :for={row <- Enum.take(@meta.rows, @limit)}
          class="flex flex-wrap items-center gap-2 text-sm"
        >
          <.build_icons kind={@kind} key={row.key} static={@static} />
          <span class="text-slate-200">{row.label}</span>
          <span class="tabular-nums text-slate-400">{pct(row.metrics.share)} Anteil</span>
          <span class={["tabular-nums", win_rate_class(row.win_rate)]}>{pct(row.win_rate)}</span>
          <span class="text-xs tabular-nums text-slate-500">({row.games})</span>
          <.low_sample_badge :if={row.low_sample} />
        </li>
      </ul>
      <.meta_source source={@meta.source} class="mt-2 block text-xs text-slate-500" />
    </div>
    """
  end

  attr :kind, :atom, required: true
  attr :key, :any, required: true
  attr :static, :map, required: true

  defp build_icons(%{kind: :skills} = assigns) do
    ~H"""
    <span class="flex items-center gap-1">
      <span
        :for={skill <- @key}
        class="inline-flex h-6 w-6 items-center justify-center rounded bg-slate-800 text-xs font-bold text-emerald-300"
      >
        {skill}
      </span>
    </span>
    """
  end

  defp build_icons(assigns) do
    assigns = assign(assigns, :icons, icons(assigns.kind, assigns.key, assigns.static))

    ~H"""
    <span :if={@icons != []} class="flex shrink-0 items-center gap-1">
      <img
        :for={{src, alt} <- @icons}
        src={src}
        alt={alt}
        title={alt}
        class="h-7 w-7 rounded border border-slate-700 bg-slate-950"
        loading="lazy"
      />
    </span>
    """
  end

  defp icons(:item_core, ids, static), do: Enum.flat_map(ids, &icons(:item, &1, static))

  defp icons(:item, id, static),
    do: [{DDragon.item_icon_url(static.version, id), name(static.items, id)}]

  defp icons(:keystone, id, static), do: rune_icon(static, id)

  defp icons(:rune_tree, {primary, secondary}, static),
    do: rune_icon(static, primary) ++ rune_icon(static, secondary)

  defp icons(:spells, ids, static) do
    for id <- ids, %{image: image, name: name} <- [Map.get(static.spells, id)] do
      {"#{@cdn}/#{static.version}/img/spell/#{image}", name}
    end
  end

  defp icons(_kind, _key, _static), do: []

  defp rune_icon(static, id) do
    case Map.get(static.runes, id) do
      %{icon: icon, name: name} when is_binary(icon) -> [{"#{@cdn}/img/#{icon}", name}]
      _ -> []
    end
  end

  defp name(catalog, id) do
    case Map.get(catalog, id) do
      %{name: name} -> name
      _ -> "Item #{id}"
    end
  end

  defp win_rate_class(rate) when is_number(rate) and rate >= 55, do: "text-emerald-400"
  defp win_rate_class(rate) when is_number(rate) and rate >= 45, do: "text-slate-100"
  defp win_rate_class(rate) when is_number(rate), do: "text-rose-400"
  defp win_rate_class(_), do: "text-slate-400"
end
