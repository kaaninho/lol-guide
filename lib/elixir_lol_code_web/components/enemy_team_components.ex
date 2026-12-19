defmodule ElixirLolCodeWeb.EnemyTeamComponents do
  @moduledoc """
  Abschnitt „Gegner-Team auf einen Blick“ der Live-Spiel-Seite (Daten: `EnemyTeam.Report`,
  Zustand aus `ElixirLolCodeWeb.EnemyTeamLoader`). Reine Darstellung, keine Fachlogik.
  """
  use Phoenix.Component

  import ElixirLolCodeWeb.ItemAdviceComponents, only: [gold: 1]
  import ElixirLolCodeWeb.MetaComponents, only: [int: 1]

  alias ElixirLolCodeWeb.DDragon

  attr :enemy_team, :map, required: true, doc: "`%{game_id, state}` aus `EnemyTeamLoader`"

  attr :game_id, :any,
    required: true,
    doc: "ID des angezeigten Spiels (veraltete Analyse ausblenden)"

  attr :version, :string, required: true

  @doc "Abschnitt „Gegner-Team auf einen Blick“."
  def enemy_team(assigns) do
    state =
      if assigns.enemy_team.game_id == assigns.game_id,
        do: assigns.enemy_team.state,
        else: :waiting

    assigns = assign(assigns, :state, state)

    ~H"""
    <section id="enemy-team" class="rounded-2xl border border-slate-800 bg-slate-900/70 p-5">
      <div class="flex flex-wrap items-baseline gap-x-3 gap-y-1">
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
          Gegner-Team auf einen Blick
        </h2>
        <span :if={match?({:ok, %{live?: true}}, @state)} class="text-xs text-emerald-400">
          inkl. Live-Werten aus dem Spiel auf diesem PC
        </span>
        <span :if={match?({:ok, %{live?: false}}, @state)} class="text-xs text-slate-500">
          ohne Live-Daten: Schadensprofil und Bedrohungen
        </span>
      </div>

      <p :if={@state == :waiting} id="enemy-team-waiting" class="mt-3 text-sm text-slate-500">
        Analysiere das Gegnerteam…
      </p>
      <p :if={match?({:error, _}, @state)} id="enemy-team-error" class="mt-3 text-sm text-rose-300">
        Das Gegnerteam konnte nicht analysiert werden.
      </p>
      <.report :if={match?({:ok, _}, @state)} report={elem(@state, 1)} version={@version} />
    </section>
    """
  end

  attr :report, :map, required: true
  attr :version, :string, required: true

  defp report(assigns) do
    ~H"""
    <div class="mt-4 space-y-5">
      <ul :if={@report.tips != []} id="enemy-team-tips" class="space-y-2">
        <li
          :for={tip <- @report.tips}
          class="rounded-xl border border-amber-900/50 bg-amber-950/30 px-3 py-2 text-sm text-amber-100"
        >
          {tip}
        </li>
      </ul>

      <div class="grid gap-5 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
        <div id="enemy-team-damage">
          <h3 class="text-xs font-semibold uppercase tracking-wider text-slate-500">
            Schadensprofil
          </h3>
          <.damage_bar damage={@report.damage} size="h-3" />
          <div class="mt-2 flex flex-wrap gap-x-4 gap-y-1 text-sm">
            <span id="enemy-team-physical" class="text-orange-300">
              Körperlich {pct(@report.damage.physical)}
            </span>
            <span id="enemy-team-magic" class="text-sky-300">
              Magisch {pct(@report.damage.magic)}
            </span>
            <span id="enemy-team-true" class="text-slate-200">
              Echt {pct(@report.damage.true_damage)}
            </span>
          </div>
          <p id="enemy-team-basis" class="mt-1 text-xs text-slate-500">
            {basis(@report)}
          </p>
        </div>

        <div>
          <h3 class="text-xs font-semibold uppercase tracking-wider text-slate-500">Bedrohungen</h3>
          <p :if={@report.threats == []} class="mt-2 text-sm text-slate-500">
            Nichts Besonderes.
          </p>
          <ul id="enemy-team-threats" class="mt-2 space-y-2">
            <li
              :for={threat <- @report.threats}
              id={"enemy-threat-#{threat.kind}"}
              class="rounded-xl bg-slate-950/40 p-3 text-sm"
            >
              <p class="font-semibold text-slate-100">
                {threat.title} <span class="font-normal text-slate-400">· {threat.detail}</span>
              </p>
              <p class="text-xs text-slate-400">{threat.advice}</p>
            </li>
          </ul>
        </div>
      </div>

      <ul class="space-y-2">
        <li
          :for={{enemy, i} <- Enum.with_index(@report.enemies)}
          id={"enemy-team-#{enemy.champion_id || i}"}
          class={[
            "flex flex-wrap items-center gap-3 rounded-xl px-3 py-2",
            status_class(enemy.live)
          ]}
        >
          <img
            :if={enemy.champion_id}
            src={DDragon.champion_icon_url(@version, enemy.champion_id)}
            alt={enemy.champion_name}
            class="h-9 w-9 shrink-0 rounded-lg bg-slate-800"
          />
          <div :if={!enemy.champion_id} class="h-9 w-9 shrink-0 rounded-lg bg-slate-800" />

          <div class="w-40 min-w-0">
            <p class="truncate font-semibold text-slate-100">
              {enemy.champion_name}
              <span
                :for={kind <- enemy.threats}
                class="ml-1 rounded bg-slate-800 px-1.5 py-0.5 text-[10px] font-medium text-slate-300"
              >
                {threat_label(kind)}
              </span>
            </p>
            <p class="text-xs text-slate-500">{source(enemy.damage)}</p>
          </div>

          <div class="min-w-32 flex-1">
            <.damage_bar :if={enemy.damage.source != :unknown} damage={enemy.damage} size="h-2" />
            <p :if={enemy.damage.source != :unknown} class="mt-1 text-xs text-slate-400">
              {pct(enemy.damage.physical)} körperlich · {pct(enemy.damage.magic)} magisch · {pct(
                enemy.damage.true_damage
              )} echt
            </p>
          </div>

          <div :if={enemy.live} class="w-56 text-right text-xs text-slate-400">
            <p>
              <.status_badge live={enemy.live} />
              Lvl {enemy.live.level} · {enemy.live.kills}/{enemy.live.deaths}/{enemy.live.assists}
            </p>
            <p>
              Items {gold(enemy.live.item_gold)} Gold · Stärke {gold(enemy.live.strength)}<span :if={
                enemy.live.relative
              }> ({signed(enemy.live.relative)} %)</span>
            </p>
          </div>
        </li>
      </ul>

      <p class="text-xs text-slate-500">
        Schadensanteile: bevorzugt aus der Meta (Silber/Gold<span :if={@report.meta}>, Patch {Enum.join(
          @report.meta.patches,
          " + "
        )}</span>), sonst Ø je Spiel aus allen gespeicherten Solo/Duo-Spielen (alle 10 Teilnehmer),
        ab {@report.min_games} Spielen je Champion, sonst grob geschätzt (Data Dragon).
        Live-Werte nur, was auch die Tab-Taste zeigt; Stärke = Item-Gold plus Level und KDA.
      </p>
    </div>
    """
  end

  attr :damage, :map, required: true
  attr :size, :string, required: true

  defp damage_bar(assigns) do
    ~H"""
    <div class={["mt-2 flex w-full overflow-hidden rounded-full bg-slate-800", @size]}>
      <div class="bg-orange-400" style={"width: #{width(@damage.physical)}%"} />
      <div class="bg-sky-400" style={"width: #{width(@damage.magic)}%"} />
      <div class="bg-slate-200" style={"width: #{width(@damage.true_damage)}%"} />
    </div>
    """
  end

  attr :live, :map, required: true

  defp status_badge(%{live: %{status: :fed}} = assigns) do
    ~H"""
    <span class="enemy-fed mr-1 rounded bg-rose-500/20 px-1.5 py-0.5 font-semibold text-rose-300">
      gefüttert
    </span>
    """
  end

  defp status_badge(%{live: %{status: :behind}} = assigns) do
    ~H"""
    <span class="enemy-behind mr-1 rounded bg-emerald-500/20 px-1.5 py-0.5 font-semibold text-emerald-300">
      hinten
    </span>
    """
  end

  defp status_badge(assigns), do: ~H""

  defp status_class(%{status: :fed}), do: "bg-rose-950/30 ring-1 ring-rose-800/60"
  defp status_class(%{status: :behind}), do: "bg-emerald-950/20"
  defp status_class(_live), do: "bg-slate-950/40"

  defp basis(%{damage: %{known: 0}}), do: "Für keinen Gegner gibt es Schadensdaten."

  defp basis(%{damage: damage}) do
    [
      damage.from_meta > 0 && "#{damage.from_meta} aus der Meta (Silber/Gold)",
      damage.from_matches > 0 && "#{damage.from_matches} aus gespeicherten Spielen",
      damage.from_ddragon > 0 && "#{damage.from_ddragon} geschätzt"
    ]
    |> Enum.filter(& &1)
    |> Enum.join(", ")
    |> then(&"Grundlage: #{&1}.")
  end

  defp source(%{source: :meta, games: games}), do: "Meta · #{int(games)} Spiele"
  defp source(%{source: :matches, games: games}), do: "#{games} Spiele"
  defp source(%{source: :ddragon, games: 0}), do: "geschätzt"
  defp source(%{source: :ddragon, games: games}), do: "geschätzt (erst #{games} Spiele)"
  defp source(_damage), do: "keine Daten"

  defp threat_label(:healing), do: "Heilung"
  defp threat_label(:hard_cc), do: "CC"
  defp threat_label(:frontline), do: "Tank"
  defp threat_label(:assassins), do: "Assassine"
  defp threat_label(:stealth), do: "Unsichtbar"

  defp width(share), do: :erlang.float_to_binary(share * 100.0, decimals: 1)

  @doc false
  def pct(share) when is_number(share), do: "#{round(share * 100)} %"

  defp signed(n) when n > 0, do: "+#{n}"
  defp signed(n), do: to_string(n)
end
