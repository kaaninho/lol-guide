defmodule ElixirLolCodeWeb.BlindPickComponents do
  @moduledoc """
  Darstellung der Blind-Pick-Hilfe (`PickHelper.Blind.Result`): Gegner-Vorhersage mit Icons,
  Bewertung des gehoverten Champions und „sicherste Blind-Picks“. Genutzt von der
  Champion-Auswahl (`ChampSelectLive`, solange kein Lane-Gegner bekannt ist) und vom
  Pick-Helfer der Erkenntnisse (ohne gewählten Gegner). Reine Funktionskomponenten; nur
  Champions, keine Spielernamen.
  """
  use ElixirLolCodeWeb, :html

  alias ElixirLolCode.PickHelper.Blind.{Pick, Result}
  alias ElixirLolCodeWeb.{DDragon, MetaComponents}

  # So viele Gegner zeigt die Vorhersage-Leiste als Icon.
  @prediction_icons 6

  attr :result, Result, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true

  @doc """
  Abschnitt „Blind-Pick“ der Champion-Auswahl: Vorhersage-Leiste, Satz zum eigenen Hover
  und die sichersten Picks aus dem Pool.
  """
  def panel(assigns) do
    ~H"""
    <div class="space-y-4">
      <.prediction result={@result} names={@names} version={@version} />
      <p
        :if={@result.focus_text}
        id="blind-focus"
        data-champion={@result.focus.champion}
        class="rounded-lg border border-sky-500/30 bg-sky-950/30 px-3 py-2 text-sm text-sky-100"
      >
        {@result.focus_text}
      </p>
      <div>
        <h3 class="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
          Sicherste Blind-Picks aus deinem Pool
        </h3>
        <.picks id="blind-picks" picks={@result.picks} names={@names} version={@version} />
      </div>
    </div>
    """
  end

  attr :result, Result, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true

  @doc "Vorhersage-Leiste: wahrscheinlichste Lane-Gegner als Icons mit Prozent und Satz."
  def prediction(assigns) do
    assigns = assign(assigns, :shown, Enum.take(assigns.result.opponents, @prediction_icons))

    ~H"""
    <div id="blind-prediction">
      <p :if={@result.opponents == []} class="text-sm text-slate-500">
        Keine Daten für eine Gegner-Vorhersage (keine Meta-Pickraten und keine eigenen Spiele in der Rolle).
      </p>
      <div :if={@result.opponents != []}>
        <p id="blind-prediction-text" class="text-sm text-slate-300">{@result.prediction}</p>
        <ol class="mt-2 flex flex-wrap gap-2">
          <li
            :for={opponent <- @shown}
            data-champion={opponent.champion}
            class="flex items-center gap-1.5 rounded-lg bg-slate-950/60 px-2 py-1"
            title={opponent_title(opponent, @names)}
          >
            <img
              src={DDragon.champion_icon_url(@version, opponent.champion)}
              alt={name(@names, opponent.champion)}
              class="h-7 w-7 rounded bg-slate-800"
            />
            <span class="text-xs tabular-nums text-slate-300">{whole(opponent.probability)}</span>
          </li>
        </ol>
      </div>
    </div>
    """
  end

  attr :picks, :list, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true
  attr :id, :string, default: nil
  attr :limit, :integer, default: nil

  @doc """
  Liste der Blind-Picks (`Blind.Pick`), sicherster zuerst: Icon, Ø über die Gegner,
  Begründung, Streuung und Abzug für das schlechteste Duell im Tooltip.
  """
  def picks(assigns) do
    assigns =
      assign(
        assigns,
        :shown,
        if(assigns.limit, do: Enum.take(assigns.picks, assigns.limit), else: assigns.picks)
      )

    ~H"""
    <p :if={@picks == []} class="text-sm text-slate-500">
      Keine eigenen Spiele in dieser Rolle – noch kein Pool für Blind-Picks.
    </p>
    <ol :if={@picks != []} id={@id} class="space-y-2">
      <li
        :for={pick <- @shown}
        data-champion={pick.champion}
        class="rounded-lg bg-slate-950/60 px-3 py-2"
      >
        <div class="flex items-start gap-3">
          <img
            src={DDragon.champion_icon_url(@version, pick.champion)}
            alt=""
            class="h-9 w-9 shrink-0 rounded-lg bg-slate-800"
          />
          <div class="min-w-0 flex-1">
            <div class="flex flex-wrap items-baseline justify-between gap-2">
              <span class="font-semibold text-slate-100">{name(@names, pick.champion)}</span>
              <span
                class={[
                  "text-sm font-semibold tabular-nums",
                  MetaComponents.win_rate_class(pick.expected)
                ]}
                title={pick_title(pick)}
              >
                Ø {decimal(pick.expected)} %
              </span>
            </div>
            <p class="text-xs text-slate-400">{pick.reason}</p>
            <p class="blind-risk text-[11px] text-slate-500">
              Streuung ±{decimal(pick.spread)} Punkte · Sicherheit {decimal(pick.safe)}
              <span :if={pick.penalty > 0}>(−{decimal(pick.penalty)} für das schlechteste Duell)</span>
            </p>
          </div>
        </div>
      </li>
    </ol>
    """
  end

  attr :picks, :list, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true

  @doc """
  Blind-Picks als kompakte Karten nebeneinander: Icon, Name, Ø und das schlechteste
  wahrscheinliche Duell (mit Gegner-Icon); Streuung und Sicherheit im Tooltip.
  """
  def pick_cards(assigns) do
    ~H"""
    <p :if={@picks == []} class="text-sm text-slate-500">
      Keine eigenen Spiele in dieser Rolle – noch kein Pool für Blind-Picks.
    </p>
    <ol :if={@picks != []} class="grid gap-2 sm:grid-cols-3">
      <li
        :for={pick <- @picks}
        data-champion={pick.champion}
        class="rounded-lg bg-slate-950/60 px-3 py-2"
        title={risk_title(pick)}
      >
        <div class="flex items-center gap-2">
          <img
            src={DDragon.champion_icon_url(@version, pick.champion)}
            alt=""
            class="h-8 w-8 shrink-0 rounded-lg bg-slate-800"
          />
          <span class="min-w-0 flex-1 truncate font-semibold text-slate-100">
            {name(@names, pick.champion)}
          </span>
          <span
            class={[
              "text-sm font-semibold tabular-nums",
              MetaComponents.win_rate_class(pick.expected)
            ]}
            title={pick_title(pick)}
          >
            Ø {decimal(pick.expected)} %
          </span>
        </div>
        <p
          :if={pick.worst}
          class="blind-worst mt-1.5 flex items-center gap-1.5 text-xs text-slate-400"
        >
          <span>schlechtestes Duell</span>
          <img
            src={DDragon.champion_icon_url(@version, pick.worst.opponent)}
            alt=""
            class="h-4 w-4 rounded bg-slate-800"
          />
          <span>{name(@names, pick.worst.opponent)}</span>
          <span class={[
            "font-semibold tabular-nums",
            MetaComponents.win_rate_class(pick.worst.win_rate)
          ]}>
            {whole(pick.worst.win_rate)}
          </span>
        </p>
        <p :if={abs(pick.comfort) >= 1} class="mt-0.5 text-[11px] text-slate-500">
          Comfort {signed(pick.comfort)}
        </p>
      </li>
    </ol>
    """
  end

  defp risk_title(%Pick{} = pick) do
    penalty =
      if pick.penalty > 0, do: " (−#{decimal(pick.penalty)} für das schlechteste Duell)", else: ""

    "#{pick.reason}\nStreuung ±#{decimal(pick.spread)} Punkte · Sicherheit #{decimal(pick.safe)}#{penalty}"
  end

  defp signed(value) when value >= 0, do: "+" <> decimal(value)
  defp signed(value), do: decimal(value)

  attr :result, :any, default: nil, doc: "`PickHelper.Blind.Result` oder `nil` (lädt noch)"
  attr :names, :map, required: true
  attr :version, :string, required: true

  @doc """
  Kleiner, abgegrenzter Block „Sicherste Blind-Picks“ für den Pick-Helfer der Erkenntnisse
  (ohne gewählten Gegner): häufigste Gegner der Rolle und die Top 3.
  """
  def safe_picks(%{result: %Result{role: role}} = assigns) when is_binary(role) do
    ~H"""
    <div
      id="blind-safe-picks"
      data-role={@result.role}
      class="mt-4 rounded-xl border border-slate-800 bg-slate-950/40 p-3"
    >
      <h3 class="text-xs font-semibold uppercase tracking-wide text-slate-500">
        Sicherste Blind-Picks · {MetaComponents.role_label(@result.role)}
        <span :if={@result.role_source == :main_role} class="normal-case tracking-normal">
          (deine Hauptrolle)
        </span>
      </h3>
      <p class="mb-2 mt-1 text-xs text-slate-500">
        Noch kein Gegner bekannt? Erwartete Winrate über die wahrscheinlichen Lane-Gegner (Meta-Pickrate gemischt mit deinen Begegnungen), mit Abzug für schlechte Duelle.
      </p>
      <p :if={@result.prediction} id="blind-safe-prediction" class="mb-2 text-xs text-slate-400">
        {@result.prediction}
      </p>
      <.pick_cards picks={Enum.take(@result.picks, 3)} names={@names} version={@version} />
    </div>
    """
  end

  def safe_picks(assigns), do: ~H""

  defp opponent_title(opponent, names) do
    meta =
      if opponent.meta_pick_rate,
        do: "Meta-Pickrate #{decimal(opponent.meta_pick_rate)} %",
        else: "keine Meta-Pickrate"

    "#{name(names, opponent.champion)}: #{decimal(opponent.probability)} % · #{meta} · du #{opponent.own_games}× gegen ihn"
  end

  defp pick_title(%Pick{} = pick) do
    "Ø Matchup #{decimal(pick.expected)} % · Comfort #{decimal(pick.comfort)} · " <>
      "Daten für #{decimal(pick.coverage)} % der Gegner"
  end

  defp name(names, id), do: Map.get(names, id, id)

  defp whole(value) when value > 0 and value < 1, do: "< 1 %"
  defp whole(value), do: "#{round(value)} %"

  defp decimal(value),
    do:
      (value / 1)
      |> Float.round(1)
      |> :erlang.float_to_binary(decimals: 1)
      |> String.replace(".", ",")
end
