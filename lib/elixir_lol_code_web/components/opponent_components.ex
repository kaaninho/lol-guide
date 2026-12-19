defmodule ElixirLolCodeWeb.OpponentComponents do
  @moduledoc """
  Darstellung des Gegner-Steckbriefs im Live-Spiel (`LiveGame.OpponentProfile`):
  Auswahlleiste der Gegner und die Steckbrief-Karte.

  Reine Funktionskomponenten: nur Formatierung und Layout. Laden/Zustand liegt in
  `ElixirLolCodeWeb.OpponentPanelComponent`.
  """
  use Phoenix.Component

  import ElixirLolCodeWeb.MetaComponents, only: [meta_source: 1]

  alias ElixirLolCodeWeb.DDragon

  @roles %{
    "TOP" => "Top",
    "JUNGLE" => "Jungle",
    "MIDDLE" => "Mid",
    "BOTTOM" => "Bot",
    "UTILITY" => "Support"
  }

  attr :enemies, :list, required: true, doc: "`LiveGame.Participant`s mit PUUID"
  attr :selected, :string, default: nil
  attr :lane, :string, default: nil
  attr :version, :string, required: true
  attr :target, :any, required: true

  def opponent_picker(assigns) do
    ~H"""
    <div class="flex flex-wrap gap-2">
      <button
        :for={e <- @enemies}
        id={"opponent-tab-#{e.puuid}"}
        type="button"
        phx-click="select_opponent"
        phx-value-puuid={e.puuid}
        phx-target={@target}
        class={[
          "flex items-center gap-2 rounded-lg border px-2 py-1 text-sm",
          if(e.puuid == @selected,
            do: "border-emerald-500 bg-emerald-950/40 text-slate-100",
            else: "border-slate-800 bg-slate-950/40 text-slate-300 hover:border-slate-600"
          )
        ]}
      >
        <.icon version={@version} id={e.champion_id} name={e.champion_name} size="h-7 w-7" />
        <span>{e.champion_name}</span>
        <span
          :if={e.puuid == @lane}
          class="rounded bg-amber-500/20 px-1.5 text-xs text-amber-300"
        >
          Lane
        </span>
      </button>
    </div>
    """
  end

  attr :profile, :map, required: true, doc: "`LiveGame.OpponentProfile`"
  attr :version, :string, required: true

  @doc "Steckbrief-Karte eines Gegners."
  def opponent_card(assigns) do
    ~H"""
    <article id={"opponent-card-#{@profile.puuid}"} class="space-y-4">
      <div class="flex flex-wrap items-center gap-3">
        <.icon
          version={@version}
          id={@profile.champion_id}
          name={@profile.champion_name}
          size="h-12 w-12"
        />
        <div class="min-w-0 flex-1">
          <p class="font-semibold text-slate-100">{@profile.champion_name}</p>
          <p class="truncate text-xs text-slate-400">
            {@profile.game_name}<span :if={@profile.tag_line} class="text-slate-600">#{@profile.tag_line}</span>
          </p>
        </div>
        <div class="text-right text-xs"><.rank profile={@profile} /></div>
      </div>

      <div :if={@profile.labels != []} class="flex flex-wrap gap-2">
        <span
          :for={l <- @profile.labels}
          class={["opponent-label rounded px-2 py-0.5 text-xs font-semibold", tone_class(l.tone)]}
        >
          {l.text}
        </span>
      </div>

      <p id="opponent-summary" class="text-sm text-slate-200">{@profile.summary}</p>

      <p :if={@profile.meta} id="opponent-meta" class="text-sm text-slate-300">
        <span class="text-slate-400">Stärke im Patch ({role(@profile.meta.role)}):</span>
        <span class={["font-semibold", win_rate_class(@profile.meta.win_rate)]}>
          {fmt(@profile.meta.win_rate)} % Siege
        </span>
        · Pickrate {fmt(@profile.meta.pick_rate)} %
        <span
          :if={@profile.meta.strength}
          class={[
            "ml-1 rounded px-1.5 py-0.5 text-xs font-semibold",
            strength_class(@profile.meta.strength)
          ]}
        >
          {strength_label(@profile.meta.strength)}
        </span>
        <br />
        <.meta_source source={@profile.meta.source} />
      </p>

      <dl class="grid grid-cols-2 gap-3 text-sm sm:grid-cols-3">
        <.stat label={"Mastery #{@profile.champion_name}"}>
          <span :if={@profile.mastery_status == :error} class="text-slate-500">nicht verfügbar</span>
          <span :if={@profile.mastery_status == :ok and @profile.mastery_points == 0}>
            nie gespielt
          </span>
          <span :if={@profile.mastery_status == :ok and @profile.mastery_points > 0}>
            Stufe {@profile.mastery_level} · {points(@profile.mastery_points)} Punkte
          </span>
        </.stat>

        <.stat label="Spiele darauf (letzte Solo/Duo)">
          {@profile.champion_games} von {@profile.games}
          <span
            :if={@profile.champion_games > 0}
            class={["ml-1 font-semibold", win_rate_class(@profile.champion_win_rate)]}
          >
            {fmt(@profile.champion_win_rate)} %
          </span>
        </.stat>

        <.stat label="KDA darauf">
          <span :if={@profile.kda == nil} class="text-slate-500">–</span>
          <span :if={@profile.kda}>
            {fmt(@profile.kda)}
            <span class="text-xs text-slate-400">
              ({fmt(@profile.avg_kills)} / {fmt(@profile.avg_deaths)} / {fmt(@profile.avg_assists)})
            </span>
          </span>
        </.stat>

        <.stat label="Serie (alle Champions)">{streak(@profile.streak)}</.stat>

        <.stat label="Hauptrolle">
          {role(@profile.main_role) || "unklar"}
          <span :if={@profile.main_role} class="text-xs text-slate-400">
            ({@profile.main_role_games} von {@profile.games})
          </span>
        </.stat>

        <.stat label="Spiele in den letzten 24 h">{@profile.games_last_24h}</.stat>
      </dl>

      <p :if={@profile.missing_games > 0} class="text-xs text-slate-500">
        {@profile.missing_games} Spiele konnten nicht geladen werden und fehlen in der Auswertung.
      </p>
    </article>
    """
  end

  attr :label, :string, required: true
  slot :inner_block, required: true

  defp stat(assigns) do
    ~H"""
    <div class="rounded-xl bg-slate-950/40 px-3 py-2">
      <dt class="text-xs text-slate-500">{@label}</dt>
      <dd class="mt-0.5 text-slate-100">{render_slot(@inner_block)}</dd>
    </div>
    """
  end

  attr :profile, :map, required: true

  defp rank(%{profile: %{rank_status: :error}} = assigns),
    do: ~H|<span class="text-slate-500">Rang nicht verfügbar</span>|

  defp rank(%{profile: %{rank_status: :skipped}} = assigns),
    do: ~H|<span class="text-slate-600">–</span>|

  defp rank(%{profile: %{solo_rank: nil}} = assigns),
    do: ~H|<span class="text-slate-400">Ungerankt (Solo/Duo)</span>|

  defp rank(assigns) do
    ~H"""
    <p class="font-semibold text-slate-100">{tier_label(@profile.solo_rank)}</p>
    <p class="text-slate-400">
      Saison: {fmt(@profile.solo_rank.win_rate)} % · {@profile.solo_rank.wins}S {@profile.solo_rank.losses}N
    </p>
    """
  end

  attr :version, :string, required: true
  attr :id, :string, default: nil
  attr :name, :string, required: true
  attr :size, :string, required: true

  defp icon(assigns) do
    ~H"""
    <img
      :if={@id}
      src={DDragon.champion_icon_url(@version, @id)}
      alt={@name}
      class={[@size, "shrink-0 rounded-lg bg-slate-800"]}
    />
    <div
      :if={!@id}
      title={@name}
      class={[@size, "flex shrink-0 items-center justify-center rounded-lg bg-slate-800 text-xs"]}
    >
      ?
    </div>
    """
  end

  # -- Darstellungshelfer ----------------------------------------------------

  defp tone_class(:danger), do: "bg-rose-500/20 text-rose-300"
  defp tone_class(:warning), do: "bg-amber-500/20 text-amber-300"
  defp tone_class(:chance), do: "bg-emerald-500/20 text-emerald-300"
  defp tone_class(_info), do: "bg-slate-700/60 text-slate-300"

  defp tier_label(%{tier: tier, rank: rank, league_points: lp}) do
    division = if tier in ~w(MASTER GRANDMASTER CHALLENGER), do: "", else: " #{rank}"
    "#{String.capitalize(tier || "")}#{division} · #{lp || 0} LP"
  end

  defp streak(nil), do: "–"
  defp streak({:win, 1}), do: "1 Sieg"
  defp streak({:win, n}), do: "#{n} Siege in Folge"
  defp streak({:loss, 1}), do: "1 Niederlage"
  defp streak({:loss, n}), do: "#{n} Niederlagen in Folge"

  defp role(nil), do: nil
  defp role(role), do: Map.get(@roles, role, role)

  defp win_rate_class(rate) when rate >= 60, do: "text-emerald-400"
  defp win_rate_class(rate) when rate >= 50, do: "text-slate-100"
  defp win_rate_class(_), do: "text-rose-400"

  defp fmt(value) when is_float(value),
    do: value |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")

  defp fmt(value), do: to_string(value)

  defp points(n) when n >= 1_000_000, do: "#{fmt(Float.round(n / 1_000_000, 1))} Mio."
  defp points(n) when n >= 1_000, do: "#{div(n, 1_000)}k"
  defp points(n), do: to_string(n)

  defp strength_label(:strong), do: "stark im Patch"
  defp strength_label(:weak), do: "schwach im Patch"
  defp strength_label(:average), do: "durchschnittlich"

  defp strength_class(:strong), do: "bg-rose-500/20 text-rose-300"
  defp strength_class(:weak), do: "bg-emerald-500/20 text-emerald-300"
  defp strength_class(:average), do: "bg-slate-800 text-slate-300"
end
