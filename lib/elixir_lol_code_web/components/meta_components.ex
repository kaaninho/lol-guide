defmodule ElixirLolCodeWeb.MetaComponents do
  @moduledoc """
  Darstellung der Meta-Ansicht (`MetaBoard.TierList`, `MetaBoard.ChampionDetail`).

  Reine Funktionskomponenten: bekommen fertige Rows und rechnen nichts Fachliches aus.
  """
  use Phoenix.Component

  import ElixirLolCodeWeb.InsightsComponents,
    only: [low_sample_badge: 1, pct: 1, num: 1, signed: 1, confidence_help: 0]

  alias ElixirLolCodeWeb.DDragon

  @roles [
    {"Top", "TOP"},
    {"Jungle", "JUNGLE"},
    {"Mid", "MIDDLE"},
    {"Bot", "BOTTOM"},
    {"Support", "UTILITY"}
  ]

  @doc "Rollen als `{Label, team_position}` in Anzeigereihenfolge."
  def roles, do: @roles

  @doc "Anzeigename einer Rolle (`nil` → „–“)."
  def role_label(nil), do: "–"

  def role_label(role) do
    Enum.find_value(@roles, role, fn {label, value} -> if value == role, do: label end)
  end

  @doc "Anzeigetext der Ligen-Auswahl."
  def tiers_label(["SILVER"]), do: "Silber"
  def tiers_label(["GOLD"]), do: "Gold"
  def tiers_label(_), do: "Silber + Gold"

  @doc "Anzeigetext der Patches (aktueller zuerst)."
  def patches_label([]), do: "–"
  def patches_label([current]), do: "Patch #{current}"
  def patches_label([current | rest]), do: "Patch #{current} + #{Enum.join(rest, ", ")}"

  # -- Tierliste --------------------------------------------------------------------

  attr :id, :string, required: true
  attr :rows, :list, required: true
  attr :version, :string, required: true
  attr :role, :string, required: true
  attr :link_params, :map, required: true

  @doc "Tabelle der Tierliste mit Champion-Icons; Klick führt zum Detail."
  def tier_table(assigns) do
    ~H"""
    <div class="-mx-4 overflow-x-auto px-4 sm:mx-0 sm:px-0">
      <table id={@id} class="w-full min-w-[42rem] text-left text-sm">
        <thead class="text-xs uppercase tracking-wide text-slate-500">
          <tr class="border-b border-slate-800">
            <th class="py-2 pr-2 font-medium">#</th>
            <th class="py-2 pr-3 font-medium">Champion</th>
            <th class="px-2 py-2 text-right font-medium">Spiele</th>
            <th class="px-2 py-2 text-right font-medium">Winrate</th>
            <th
              class="cursor-help px-2 py-2 text-right font-medium underline decoration-dotted"
              title={confidence_help()}
            >
              Vorsichtig
            </th>
            <th class="px-2 py-2 text-right font-medium">Pick</th>
            <th class="px-2 py-2 text-right font-medium">Ø KDA</th>
            <th class="px-2 py-2 font-medium">Schaden</th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={{row, index} <- Enum.with_index(@rows, 1)}
            id={"#{@id}-#{row.champion}"}
            data-pool={to_string(row.in_pool)}
            class={[
              "border-b border-slate-800/60 last:border-0 hover:bg-slate-800/40",
              row.low_sample && "opacity-60"
            ]}
          >
            <td class="py-2 pr-2 tabular-nums text-slate-500">{index}</td>
            <td class="py-2 pr-3">
              <.link
                patch={detail_path(row.champion, @role, @link_params)}
                class="flex items-center gap-2 text-slate-100 hover:text-emerald-300"
              >
                <img
                  src={DDragon.champion_icon_url(@version, row.champion)}
                  alt=""
                  class="h-8 w-8 rounded border border-slate-700"
                  loading="lazy"
                />
                <span class="font-medium">{row.label}</span>
                <span
                  :if={row.in_pool}
                  class="rounded-full bg-emerald-900/60 px-1.5 py-0.5 text-[10px] font-medium text-emerald-300"
                  title="Spielst du selbst oft auf Mid/Top"
                >
                  Dein Pool
                </span>
                <.low_sample_badge :if={row.low_sample} />
              </.link>
            </td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-300">{row.games}</td>
            <td class={["px-2 py-2 text-right tabular-nums", win_rate_class(row.win_rate)]}>
              {pct(row.win_rate)}
            </td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-300">{pct(row.confidence)}</td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-400">{pct(row.pick_rate)}</td>
            <td
              class="px-2 py-2 text-right tabular-nums text-slate-300"
              title={"#{num(row.kills)} / #{num(row.deaths)} / #{num(row.assists)}"}
            >
              {kda(row.kda)}
            </td>
            <td class="px-2 py-2"><.damage_bar damage={row.damage} /></td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :damage, :map, required: true

  @doc "Schmaler Balken mit körperlich/magisch/echt-Anteilen."
  def damage_bar(assigns) do
    ~H"""
    <div
      :if={@damage.physical || @damage.magic || @damage.true}
      class="flex h-2 w-24 overflow-hidden rounded-full bg-slate-800"
      title={"körperlich #{pct(@damage.physical)} · magisch #{pct(@damage.magic)} · echt #{pct(@damage.true)}"}
    >
      <div class="bg-orange-400" style={"width: #{width(@damage.physical)}%"} />
      <div class="bg-sky-400" style={"width: #{width(@damage.magic)}%"} />
      <div class="bg-slate-200" style={"width: #{width(@damage.true)}%"} />
    </div>
    <span :if={!(@damage.physical || @damage.magic || @damage.true)} class="text-slate-500">–</span>
    """
  end

  # -- Matchups -----------------------------------------------------------------------

  attr :id, :string, required: true
  attr :rows, :list, required: true
  attr :version, :string, required: true
  attr :empty, :string, default: "Noch zu wenige Spiele."

  @doc "Matchup-Tabelle mit Ø Gold-/CS-Differenz bei Minute 10 und 15."
  def matchup_table(assigns) do
    ~H"""
    <p :if={@rows == []} class="text-sm text-slate-500">{@empty}</p>
    <div :if={@rows != []} class="-mx-4 overflow-x-auto px-4 sm:mx-0 sm:px-0">
      <table id={@id} class="w-full min-w-[36rem] text-left text-sm">
        <thead class="text-xs uppercase tracking-wide text-slate-500">
          <tr class="border-b border-slate-800">
            <th class="py-2 pr-3 font-medium">Gegen</th>
            <th class="px-2 py-2 text-right font-medium">Spiele</th>
            <th class="px-2 py-2 text-right font-medium">Winrate</th>
            <th class="px-2 py-2 text-right font-medium" title="Ø Gold-Differenz bei Minute 10 / 15">
              Gold @10 / @15
            </th>
            <th class="px-2 py-2 text-right font-medium" title="Ø CS-Differenz bei Minute 10 / 15">
              CS @10 / @15
            </th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={row <- @rows}
            class={["border-b border-slate-800/60 last:border-0", row.low_sample && "opacity-60"]}
          >
            <td class="py-2 pr-3">
              <div class="flex items-center gap-2 text-slate-200">
                <img
                  src={DDragon.champion_icon_url(@version, row.opponent)}
                  alt=""
                  class="h-7 w-7 rounded border border-slate-700"
                  loading="lazy"
                />
                <span>{row.label}</span>
                <.low_sample_badge :if={row.low_sample} />
              </div>
            </td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-300">{row.games}</td>
            <td class={["px-2 py-2 text-right tabular-nums", win_rate_class(row.win_rate)]}>
              {pct(row.win_rate)}
            </td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-300">
              <span class={diff_class(row.gold_diff_10)}>{signed(round_or_nil(row.gold_diff_10))}</span>
              /
              <span class={diff_class(row.gold_diff_15)}>{signed(round_or_nil(row.gold_diff_15))}</span>
            </td>
            <td class="px-2 py-2 text-right tabular-nums text-slate-300">
              <span class={diff_class(row.cs_diff_10)}>{signed(row.cs_diff_10)}</span>
              / <span class={diff_class(row.cs_diff_15)}>{signed(row.cs_diff_15)}</span>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  # -- Formatierung ---------------------------------------------------------------------

  @doc false
  def detail_path(champion, role, params) do
    query = params |> Map.put("role", role) |> Map.reject(fn {_k, v} -> v in [nil, ""] end)
    "/meta/#{URI.encode(champion, &URI.char_unreserved?/1)}?" <> URI.encode_query(query)
  end

  defp kda(nil), do: "–"
  defp kda(value), do: :erlang.float_to_binary(value / 1, decimals: 2) |> String.replace(".", ",")

  defp width(nil), do: 0
  defp width(value), do: value

  defp round_or_nil(nil), do: nil
  defp round_or_nil(value), do: round(value)

  defp diff_class(value) when is_number(value) and value > 0, do: "text-emerald-400"
  defp diff_class(value) when is_number(value) and value < 0, do: "text-rose-400"
  defp diff_class(_), do: "text-slate-400"

  @doc false
  def win_rate_class(rate) when is_number(rate) and rate >= 52, do: "text-emerald-400"
  def win_rate_class(rate) when is_number(rate) and rate >= 48, do: "text-slate-100"
  def win_rate_class(rate) when is_number(rate), do: "text-rose-400"
  def win_rate_class(_), do: "text-slate-400"

  # -- Meta-Werte neben eigenen Werten (Herkunft, Vergleich) ------------------

  @tier_names %{"SILVER" => "Silber", "GOLD" => "Gold"}

  attr :source, :map, required: true, doc: "`Meta.Source`"
  attr :id, :string, default: nil
  attr :class, :string, default: "text-xs text-slate-500"

  @doc "Herkunft eines Meta-Werts, mit Hinweis bei wenigen Daten."
  def meta_source(assigns) do
    ~H"""
    <span id={@id} class={@class}>
      {source_text(@source)}
      <span
        :if={@source.low_sample?}
        class="ml-1 whitespace-nowrap rounded-full bg-amber-950/60 px-1.5 py-0.5 text-[10px] font-medium text-amber-300"
        title={"Weniger als #{@source.min_games} Spiele – der Meta-Wert ist unsicher"}
      >
        wenige Daten
      </span>
    </span>
    """
  end

  attr :blended, :map, required: true, doc: "`Meta.Blended`"
  attr :kind, :atom, default: :rate, values: [:rate, :diff, :diff1]
  attr :id, :string, default: nil

  @doc "„Meta: 48 % (1.234) · du: 61 % (62)“ (bzw. Diffs mit Vorzeichen)."
  def meta_vs_own(assigns) do
    ~H"""
    <span id={@id} class="tabular-nums">
      <span class="text-sky-300">Meta: {value(@kind, @blended.meta)}</span>
      <span class="text-slate-500">({int(@blended.meta_games)})</span>
      <span class="text-slate-600">·</span>
      <span class="text-slate-200">du: {value(@kind, @blended.own)}</span>
      <span class="text-slate-500">({int(@blended.own_games)})</span>
    </span>
    """
  end

  @doc "Text der Herkunft, z. B. „Meta Silber/Gold · Patch 16.24 + 16.23 · 1.234 Spiele“."
  def source_text(source) do
    tiers = Enum.map_join(source.tiers, "/", &Map.get(@tier_names, &1, &1))
    patches = Enum.join(source.patches, " + ")
    "Meta #{tiers} · Patch #{patches} · #{int(source.games)} #{games_word(source.games)}"
  end

  @doc "Ganzzahl mit Tausenderpunkt (`1234` → „1.234“)."
  def int(nil), do: "–"

  def int(value) when is_integer(value) do
    value
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1.")
    |> String.reverse()
  end

  defp value(:rate, value), do: pct(value)
  defp value(:diff, nil), do: "–"
  defp value(:diff, value), do: signed(round(value))
  defp value(:diff1, value), do: signed(value)

  defp games_word(1), do: "Spiel"
  defp games_word(_), do: "Spiele"
end
