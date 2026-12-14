defmodule ElixirLolCodeWeb.BuildsComponents do
  @moduledoc """
  Darstellung der Build-Analyse (`Builds.Analysis`): Tabellen mit Data-Dragon-Icons.

  Reine Funktionskomponenten: bekommen fertige Rows und die statischen Daten
  (`%{version, items, runes, spells}`) und rechnen nichts Fachliches aus.
  """
  use Phoenix.Component

  import ElixirLolCodeWeb.InsightsComponents, only: [low_sample_badge: 1, pct: 1]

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

  @doc """
  Tabelle einer Build-Auswertung: Icons + Name, Spiele, S/N, Winrate, vorsichtige Winrate.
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
          </tr>
        </tbody>
      </table>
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
