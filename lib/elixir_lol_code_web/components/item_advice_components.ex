defmodule ElixirLolCodeWeb.ItemAdviceComponents do
  @moduledoc """
  Abschnitt „Nächstes Item“ der Live-Spiel-Seite (Daten: `ItemAdvice.Advice`, Zustand
  aus `ElixirLolCodeWeb.ItemAdvicePoller`). Reine Darstellung, keine Fachlogik.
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

    ~H"""
    <div id="item-advice-live" class="mt-4 grid gap-5 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
      <div class="space-y-4">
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

        <h3 class="text-xs font-semibold uppercase tracking-wider text-slate-500">
          Nächstes Item (Kaufpfad)
        </h3>
        <div :if={@advice.next_item} id="item-advice-next" class="flex items-center gap-3">
          <.item_icon version={@version} id={@advice.next_item.key} size="h-14 w-14" />
          <div>
            <p class="text-lg font-semibold text-slate-100">
              {@advice.next_item.label}
              <.low_sample_badge :if={@advice.next_item.low_sample} />
            </p>
            <p class="text-xs text-slate-400">
              {@advice.next_item.games} {games(@advice.next_item.games)} · {pct(
                @advice.next_item.win_rate
              )} Siege · vorsichtig {pct(@advice.next_item.confidence)}
            </p>
            <p class="text-xs text-slate-500">{basis_text(@advice.basis)}</p>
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

        <p :if={!@advice.next_item} id="item-advice-no-data" class="text-sm text-slate-400">
          Noch keine eigenen Spiele mit {@advice.champion_name || "diesem Champion"} und bekannter
          Kaufreihenfolge – lade die Historie auf der Profilseite.
        </p>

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

        <div
          :if={@advice.next_item}
          id="item-advice-buy-now"
          class="rounded-xl bg-slate-950/40 p-3 text-sm"
        >
          <p :if={@advice.complete_now?} class="text-emerald-300">
            Mit {gold(@advice.gold)} Gold: {@advice.next_item.label} komplett ({gold(
              @advice.target_cost
            )})
          </p>
          <p :if={!@advice.complete_now? && @advice.buy_now != []} class="text-slate-200">
            Mit {gold(@advice.gold)} Gold: {Enum.map_join(@advice.buy_now, " + ", &purchase_label/1)}
          </p>
          <p :if={!@advice.complete_now? && @advice.buy_now == []} class="text-slate-400">
            Mit {gold(@advice.gold)} Gold reicht es noch für keine Komponente.
          </p>
          <p :if={!@advice.complete_now? && @advice.target_cost} class="mt-1 text-xs text-slate-500">
            {@advice.next_item.label} kostet dich noch {gold(@advice.target_cost)} Gold
            (eigene Komponenten angerechnet).
          </p>
        </div>
      </div>

      <div>
        <h3 class="text-xs font-semibold uppercase tracking-wider text-slate-500">
          Situativ empfohlen
        </h3>
        <p
          :if={@advice.situational == [] and @hints == []}
          class="mt-2 text-sm text-slate-500"
        >
          Keine besonderen Anpassungen nötig.
        </p>
        <.situational
          :if={@advice.situational != []}
          recommendations={@advice.situational}
          version={@version}
          class="mt-2"
        />
        <ul :if={@hints != []} id="item-advice-hints" class="mt-2 space-y-2">
          <li
            :for={hint <- @hints}
            id={"item-hint-#{hint.kind}"}
            class="flex items-start gap-3 rounded-xl bg-slate-950/40 p-3 text-sm"
          >
            <.item_icon :if={hint.item_id} version={@version} id={hint.item_id} size="h-9 w-9" />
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

        <p class="mt-3 text-xs text-slate-500">
          Grundlage Kaufpfad: {@advice.champion_games} eigene Spiele mit {@advice.champion_name} mit Kaufreihenfolge. Situativ: Gegner-Items, Level und K/D/A per Tab – nur im Spiel
          sichtbare Infos.
        </p>
      </div>
    </div>
    """
  end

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
        class={[
          "flex items-start gap-3 rounded-xl",
          @size == :compact && "text-sm",
          @size == :normal && "bg-slate-950/40 p-3 text-sm",
          @size == :large && "bg-slate-950/40 p-3 text-lg"
        ]}
      >
        <.item_icon version={@version} id={rec.item_id} size={icon_size(@size)} />
        <div class="min-w-0">
          <p class={["font-semibold text-slate-100", @size == :large && "text-2xl"]}>
            {rec.name}
            <span class={["font-normal", cost_class(rec)]}>· {cost_text(rec)}</span>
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

  defp basis_text(:win_rate),
    do: "Beste vorsichtige Winrate deiner Spiele mit denselben fertigen Items als Anfang."

  defp basis_text(:frequency),
    do: "Wenige Spiele mit diesem Anfang – das häufigste nächste Item."

  defp basis_text(:relaxed),
    do:
      "Kein Spiel mit genau diesem Anfang – häufigstes nächstes Item aus Spielen mit diesen Items."

  defp basis_text(:popular),
    do: "Deine fertigen Items passen zu keinem eigenen Build – dein häufigstes fehlendes Item."

  defp basis_text(:meta),
    do:
      "Zu wenige eigene Spiele – häufigster nächster Schritt der Meta-Kernpfade mit diesem Anfang."

  defp basis_text(_), do: ""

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
