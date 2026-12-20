defmodule ElixirLolCodeWeb.ItemAdviceComponents do
  @moduledoc """
  Abschnitt „Nächstes Item“ der Live-Spiel-Seite (Daten: `ItemAdvice.Advice`, Zustand
  aus `ElixirLolCodeWeb.ItemAdvicePoller`): oben genau ein „Kauf jetzt“ (`buy_now/1`,
  `ItemAdvice.BuyNow`) mit Plan-Leiste, darunter aufklappbar der Kaufpfad im Detail und
  „Weitere Antworten auf das Gegnerteam“. Reine Darstellung, keine Fachlogik.
  """
  use Phoenix.Component

  import ElixirLolCodeWeb.InsightsComponents, only: [low_sample_badge: 1, pct: 1]
  import ElixirLolCodeWeb.MetaComponents, only: [meta_source: 1]

  alias ElixirLolCodeWeb.DDragon

  attr :state, :any, required: true, doc: "Zustand aus `ItemAdvicePoller` (siehe dort)"
  attr :version, :string, required: true, doc: "Fallback-Version für Item-Bilder"

  @doc "Abschnitt „Nächstes Item“ für den jeweiligen Polling-Zustand."
  def item_advice(assigns) do
    ~H"""
    <section id="item-advice" class="rounded-2xl border border-slate-800 bg-slate-900/70 p-5">
      <div class="flex flex-wrap items-baseline gap-x-3 gap-y-1">
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">Nächstes Item</h2>
        <span class="text-xs text-slate-500">Live aus dem Spiel auf diesem PC</span>
      </div>

      <.status :if={!match?({:ok, _}, @state)} state={@state} />
      <.advice :if={match?({:ok, _}, @state)} advice={elem(@state, 1)} version={@version} />
    </section>
    """
  end

  attr :state, :any, required: true

  defp status(%{state: :not_in_game} = assigns) do
    ~H"""
    <p id="item-advice-not-in-game" class="mt-3 text-sm text-slate-400">
      Live-Daten erst sichtbar, wenn das Spiel auf diesem PC läuft.
    </p>
    """
  end

  defp status(%{state: {:other_player, _}} = assigns) do
    ~H"""
    <p id="item-advice-other-player" class="mt-3 text-sm text-slate-400">
      Auf diesem PC spielt gerade <span class="font-semibold text-slate-200">{elem(@state, 1) ||
        "jemand anderes"}</span>. Die Empfehlung gibt es nur für den Spieler am PC.
    </p>
    """
  end

  defp status(%{state: {:error, _}} = assigns) do
    ~H"""
    <p id="item-advice-error" class="mt-3 text-sm text-rose-300">
      Die Live-Daten des Spiels konnten nicht gelesen werden. Neuer Versuch gleich.
    </p>
    """
  end

  defp status(assigns) do
    ~H"""
    <p id="item-advice-waiting" class="mt-3 text-sm text-slate-500">Suche Live-Daten…</p>
    """
  end

  attr :advice, :map, required: true
  attr :version, :string, required: true

  defp advice(assigns) do
    assigns =
      assigns
      |> assign(:version, assigns.advice.version || assigns.version)
      |> assign(:hints, uncovered_hints(assigns.advice))
      |> assign(:answers, other_answers(assigns.advice))

    ~H"""
    <div id="item-advice-live" class="mt-4 space-y-4">
      <div class="flex flex-wrap items-center gap-2 text-sm text-slate-400">
        <span id="item-advice-gold" class="font-semibold text-amber-300">
          {gold(@advice.gold)} Gold
        </span>
        <span :if={@advice.owned_finished != []}>· Fertig:</span>
        <.item_icon
          :for={id <- @advice.owned_finished}
          version={@version}
          id={id}
          size="h-6 w-6"
        />
      </div>

      <.buy_now
        :if={@advice.decision}
        id="item-advice-decision"
        decision={@advice.decision}
        version={@version}
      />

      <p :if={!@advice.next_item} id="item-advice-no-data" class="text-sm text-slate-400">
        Noch keine eigenen Spiele mit {@advice.champion_name || "diesem Champion"} und bekannter
        Kaufreihenfolge – lade die Historie auf der Profilseite.
      </p>

      <div class="grid gap-4 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
        <details
          :if={@advice.next_item}
          id="item-advice-path"
          class="group rounded-xl bg-slate-950/30 p-3"
        >
          <summary class="cursor-pointer text-xs font-semibold uppercase tracking-wider text-slate-500 hover:text-slate-300">
            Kaufpfad im Detail
          </summary>
          <div class="mt-3 space-y-3">
            <div id="item-advice-next" class="flex items-start gap-3">
              <.item_icon version={@version} id={@advice.next_item.key} size="h-10 w-10" />
              <div class="min-w-0 space-y-1">
                <p class="flex flex-wrap items-center gap-2 font-semibold text-slate-100">
                  {@advice.next_item.label}
                  <.tier_badge :if={@advice.next_tier} tier={@advice.next_tier} />
                  <.low_sample_badge :if={@advice.next_item.low_sample} />
                </p>
                <p class="text-xs text-slate-400">
                  {@advice.next_item.games} {games(@advice.next_item.games)} · {pct(
                    @advice.next_item.win_rate
                  )} Siege · vorsichtig {pct(@advice.next_item.confidence)}
                </p>
                <ul
                  :if={@advice.next_reasons != []}
                  id="item-advice-reasons"
                  class="list-disc space-y-0.5 pl-4 text-sm text-slate-300 marker:text-slate-600"
                >
                  <li :for={reason <- @advice.next_reasons}>{reason}</li>
                </ul>
                <p id="item-advice-origin" class="text-xs">
                  <.meta_source
                    :if={@advice.meta_source}
                    source={@advice.meta_source}
                    class="text-sky-300"
                  />
                  <span :if={!@advice.meta_source} class="text-slate-500">aus deinen Spielen</span>
                </p>
              </div>
            </div>

            <div
              :if={@advice.alternatives != []}
              id="item-advice-alternatives"
              class="text-xs text-slate-400"
            >
              Alternativ:
              <span :for={row <- @advice.alternatives} class="ml-2 inline-flex items-center gap-1">
                <.item_icon version={@version} id={row.key} size="h-5 w-5" />
                {row.label} <span class="text-slate-500">({row.games}, {pct(row.win_rate)})</span>
              </span>
            </div>

            <div id="item-advice-buy-now" class="text-sm">
              <p :if={@advice.complete_now?} class="text-emerald-300">
                Mit {gold(@advice.gold)} Gold: {@advice.next_item.label} komplett ({gold(
                  @advice.target_cost
                )})
              </p>
              <p :if={!@advice.complete_now? && @advice.buy_now != []} class="text-slate-200">
                Mit {gold(@advice.gold)} Gold: {Enum.map_join(
                  @advice.buy_now,
                  " + ",
                  &purchase_label/1
                )}
              </p>
              <p :if={!@advice.complete_now? && @advice.buy_now == []} class="text-slate-400">
                Mit {gold(@advice.gold)} Gold reicht es noch für keine Komponente.
              </p>
              <p
                :if={!@advice.complete_now? && @advice.target_cost}
                class="mt-1 text-xs text-slate-500"
              >
                {@advice.next_item.label} kostet dich noch {gold(@advice.target_cost)} Gold
                (eigene Komponenten angerechnet).
              </p>
            </div>
          </div>
        </details>

        <details id="item-advice-answers" open class="rounded-xl bg-slate-950/30 p-3">
          <summary class="cursor-pointer text-xs font-semibold uppercase tracking-wider text-slate-500 hover:text-slate-300">
            Weitere Antworten auf das Gegnerteam
          </summary>
          <p :if={@answers == [] and @hints == []} class="mt-2 text-sm text-slate-500">
            Keine weiteren Anpassungen nötig.
          </p>
          <.situational
            :if={@answers != []}
            recommendations={@answers}
            version={@version}
            size={:compact}
            class="mt-2"
          />
          <ul :if={@hints != []} id="item-advice-hints" class="mt-2 space-y-2">
            <li
              :for={hint <- @hints}
              id={"item-hint-#{hint.kind}"}
              class="flex items-start gap-3 text-sm"
            >
              <.item_icon :if={hint.item_id} version={@version} id={hint.item_id} size="h-8 w-8" />
              <div>
                <p class="font-semibold text-slate-100">
                  {hint.title}<span :if={hint.item_name} class="font-normal text-slate-300">: {hint.item_name} ({gold(
                    hint.item_gold
                  )})</span>
                </p>
                <p class="text-xs text-slate-400">{hint.reason}</p>
              </div>
            </li>
          </ul>
        </details>
      </div>

      <p class="text-xs text-slate-500">
        Grundlage Kaufpfad: {@advice.champion_games} eigene Spiele mit {@advice.champion_name} mit Kaufreihenfolge. Gegnerteam: Gegner-Items, Level und K/D/A per Tab – nur im
        Spiel sichtbare Infos.
      </p>
    </div>
    """
  end

  attr :decision, :map, required: true, doc: "`ItemAdvice.BuyNow`"
  attr :version, :string, required: true
  attr :id, :string, default: "item-advice-decision"
  attr :size, :atom, default: :normal, values: [:normal, :compact, :large]

  @doc """
  Die eine Kaufentscheidung „Kauf jetzt“: Item-Bild, Name, Stufe, ein Begründungssatz,
  Teilkauf-Zeile und Plan-Leiste. `size`: `:normal` (Live-Seite), `:compact`
  (Übersicht), `:large` (Zweitbildschirm).
  """
  def buy_now(assigns) do
    ~H"""
    <div
      id={@id}
      data-source={@decision.source}
      data-mode={@decision.mode}
      class={[
        "rounded-xl",
        @size != :compact && "border-l-4 bg-slate-950/60 p-4",
        @size != :compact && decision_border(@decision)
      ]}
    >
      <p
        :if={@size != :compact}
        class={[
          "font-semibold uppercase tracking-wider",
          if(@decision.mode == :acute, do: "text-rose-300", else: "text-emerald-300"),
          if(@size == :large, do: "text-sm", else: "text-xs")
        ]}
      >
        Kauf jetzt
      </p>
      <div class={["flex items-start", if(@size == :compact, do: "gap-2", else: "mt-2 gap-3")]}>
        <.item_icon version={@version} id={@decision.item_id} size={buy_icon_size(@size)} />
        <div class="min-w-0 space-y-1">
          <p class={[
            "flex flex-wrap items-center gap-2 font-semibold",
            @size == :large && "text-3xl font-bold text-emerald-300",
            @size == :normal && "text-lg text-slate-100",
            @size == :compact && "text-sm text-slate-100"
          ]}>
            <span>{@decision.name}</span>
            <.tier_badge
              :if={@decision.tier}
              tier={@decision.tier}
              size={if @size == :large, do: :large, else: :normal}
            />
          </p>
          <p
            :if={@decision.reason}
            id={"#{@id}-reason"}
            class={["text-slate-300", reason_size(@size)]}
          >
            {@decision.reason}
          </p>
          <p
            :if={@decision.purchase_line}
            id={"#{@id}-purchase"}
            class={[
              purchase_size(@size),
              if(@decision.complete_now? or @decision.parts != [],
                do: "font-semibold text-emerald-300",
                else: "text-amber-300"
              )
            ]}
          >
            {@decision.purchase_line}
          </p>
        </div>
      </div>
      <.plan_bar
        :if={length(@decision.plan) > 1}
        id={"#{@id}-plan"}
        plan={@decision.plan}
        version={@version}
        size={@size}
      />
    </div>
    """
  end

  attr :plan, :list, required: true, doc: "`[ItemAdvice.PlanStep]`"
  attr :version, :string, required: true
  attr :id, :string, required: true
  attr :size, :atom, default: :normal, values: [:normal, :compact, :large]

  @doc "Plan-Leiste „Plan: A → B → C“ mit kleinen Item-Bildern."
  def plan_bar(assigns) do
    ~H"""
    <ol
      id={@id}
      class={[
        "flex flex-wrap items-center gap-x-1.5 gap-y-1 text-slate-300",
        if(@size == :compact, do: "mt-1", else: "mt-3"),
        plan_text_size(@size)
      ]}
    >
      <li class="text-slate-500">Plan:</li>
      <li
        :for={{step, index} <- Enum.with_index(@plan)}
        id={"#{@id}-#{step.item_id}"}
        data-source={step.source}
        class="inline-flex items-center gap-1.5"
      >
        <span :if={index > 0} class="text-slate-600">→</span>
        <.item_icon version={@version} id={step.item_id} size={plan_icon_size(@size)} />
        <span class={step.source == :situational && "text-sky-200"}>{step.name}</span>
      </li>
    </ol>
    """
  end

  @doc """
  Situative Empfehlungen ohne das Item, das schon als „Kauf jetzt“ oben steht
  („Weitere Antworten auf das Gegnerteam“).
  """
  def other_answers(%{decision: %{item_id: id}, situational: situational}),
    do: Enum.reject(situational, &(&1.item_id == id))

  def other_answers(%{situational: situational}), do: situational

  defp decision_border(%{mode: :acute}), do: "border-rose-400"
  defp decision_border(_decision), do: "border-emerald-400"

  defp buy_icon_size(:large), do: "h-20 w-20"
  defp buy_icon_size(:compact), do: "h-8 w-8"
  defp buy_icon_size(_size), do: "h-14 w-14"

  defp reason_size(:large), do: "text-lg"
  defp reason_size(_size), do: "text-xs"

  defp purchase_size(:large), do: "text-2xl"
  defp purchase_size(:compact), do: "text-xs"
  defp purchase_size(_size), do: "text-sm"

  defp plan_text_size(:large), do: "text-lg"
  defp plan_text_size(_size), do: "text-xs"

  defp plan_icon_size(:large), do: "h-10 w-10"
  defp plan_icon_size(:compact), do: "h-5 w-5"
  defp plan_icon_size(_size), do: "h-6 w-6"

  attr :recommendations, :list, required: true, doc: "`[ItemAdvice.Recommendation]`"
  attr :version, :string, required: true
  attr :limit, :integer, default: 3
  attr :size, :atom, default: :normal, values: [:normal, :compact, :large]
  attr :id, :string, default: "item-advice-situational"
  attr :class, :string, default: nil

  @doc """
  Situative Item-Empfehlungen mit Begründung und den betroffenen Gegnern (Icons).
  `size`: `:normal` (Live-Seite), `:compact` (Übersicht), `:large` (Zweitbildschirm).
  """
  def situational(assigns) do
    assigns = assign(assigns, :shown, Enum.take(assigns.recommendations, assigns.limit))

    ~H"""
    <ul id={@id} class={["space-y-2", @class]}>
      <li
        :for={rec <- @shown}
        id={"#{@id}-#{rec.item_id}"}
        data-need={rec.need}
        data-tier={rec.tier}
        class={[
          "flex items-start gap-3 rounded-xl",
          @size != :compact && tier_border(rec.tier),
          @size == :compact && "text-sm",
          @size == :normal && "bg-slate-950/40 p-3 text-sm",
          @size == :large && "bg-slate-950/40 p-3 text-lg"
        ]}
      >
        <.item_icon version={@version} id={rec.item_id} size={icon_size(@size)} />
        <div class="min-w-0">
          <p class={[
            "flex flex-wrap items-center gap-x-2 gap-y-1 font-semibold text-slate-100",
            @size == :large && "text-2xl"
          ]}>
            <span>{rec.name}</span>
            <.tier_badge tier={rec.tier} size={if @size == :large, do: :large, else: :normal} />
            <span class={["text-sm font-normal", cost_class(rec)]}>{cost_text(rec)}</span>
          </p>
          <p class={[
            "text-slate-400",
            @size == :normal && "text-xs",
            @size == :compact && "text-xs"
          ]}>
            {rec.reason}
          </p>
          <div :if={rec.champions != []} class="mt-1 flex flex-wrap gap-1">
            <img
              :for={champion <- rec.champions}
              src={DDragon.champion_icon_url(@version, champion.champion_id)}
              alt={champion.champion_name}
              title={champion.champion_name}
              class={[champion_size(@size), "rounded-full bg-slate-800"]}
            />
          </div>
        </div>
      </li>
    </ul>
    """
  end

  attr :tier, :atom,
    required: true,
    doc:
      "`Recommendation.tier` (`:strong`, `:recommended`, `:optional`) oder `Advice.next_tier` " <>
        "(`:standard`, `:tentative`)"

  attr :size, :atom, default: :normal, values: [:normal, :large]

  @doc """
  Stufe einer Empfehlung als farbiges Badge: „Sehr stark empfohlen“ (grün, kräftig),
  „Empfohlen“ (blau), „Kann man machen“ (grau); für den Kaufpfad „Standard-Kauf“ bzw.
  „Wenige Daten“.
  """
  def tier_badge(assigns) do
    ~H"""
    <span
      data-tier-badge={@tier}
      class={[
        "inline-flex items-center whitespace-nowrap rounded-full font-semibold",
        if(@size == :large, do: "px-3 py-1 text-base", else: "px-2 py-0.5 text-[11px]"),
        tier_class(@tier)
      ]}
    >
      {tier_label(@tier)}
    </span>
    """
  end

  @doc "Anzeigetext einer Stufe (siehe `tier_badge/1`)."
  def tier_label(:strong), do: "Sehr stark empfohlen"
  def tier_label(:recommended), do: "Empfohlen"
  def tier_label(:optional), do: "Kann man machen"
  def tier_label(:standard), do: "Standard-Kauf"
  def tier_label(:tentative), do: "Wenige Daten"
  def tier_label(_tier), do: ""

  defp tier_class(:strong), do: "bg-emerald-400 text-emerald-950 shadow shadow-emerald-500/30"
  defp tier_class(:recommended), do: "bg-sky-900/70 text-sky-200"
  defp tier_class(:standard), do: "bg-emerald-900/60 text-emerald-200"
  defp tier_class(:tentative), do: "bg-amber-950/60 text-amber-300"
  defp tier_class(_optional), do: "bg-slate-800 text-slate-400"

  defp tier_border(:strong), do: "border-l-4 border-emerald-400"
  defp tier_border(:recommended), do: "border-l-4 border-sky-700"
  defp tier_border(_tier), do: "border-l-4 border-slate-700"

  defp icon_size(:compact), do: "h-8 w-8"
  defp icon_size(:large), do: "h-14 w-14"
  defp icon_size(_size), do: "h-10 w-10"

  defp champion_size(:large), do: "h-8 w-8"
  defp champion_size(_size), do: "h-5 w-5"

  defp cost_text(%{complete_now?: true}), do: "jetzt kaufbar"
  defp cost_text(%{cost: cost}), do: "noch #{gold(cost)} Gold"

  defp cost_class(%{complete_now?: true}), do: "text-emerald-300"
  defp cost_class(_rec), do: "text-slate-400"

  # Pauschale Hinweise ohne Dopplungen: weg, wenn ihr Item schon situativ empfohlen ist
  # oder sie ohne Item einen Bedarf nennen, den eine Empfehlung deckt.
  defp uncovered_hints(advice) do
    items = MapSet.new(advice.situational, & &1.item_id)
    covered = advice.situational |> Enum.flat_map(&[&1.need | &1.also]) |> MapSet.new()

    Enum.reject(advice.hints, fn hint ->
      MapSet.member?(items, hint.item_id) or
        (is_nil(hint.item_id) and MapSet.member?(covered, hint.kind))
    end)
  end

  attr :version, :string, required: true
  attr :id, :integer, required: true
  attr :size, :string, required: true

  defp item_icon(assigns) do
    ~H"""
    <img
      src={DDragon.item_icon_url(@version, @id)}
      alt={"Item #{@id}"}
      class={[@size, "shrink-0 rounded bg-slate-800"]}
    />
    """
  end

  defp purchase_label(purchase), do: "#{purchase.name} (#{gold(purchase.cost)})"

  defp games(1), do: "Spiel"
  defp games(_), do: "Spiele"

  @doc false
  def gold(nil), do: "–"

  def gold(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1.")
    |> String.reverse()
  end
end
