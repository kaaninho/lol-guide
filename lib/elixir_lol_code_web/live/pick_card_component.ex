defmodule ElixirLolCodeWeb.PickCardComponent do
  @moduledoc """
  Aufklappbare Matchup-Karte eines Pick-Helfer-Vorschlags (Erkenntnisse und
  Champion-Auswahl). Umschließt die Vorschlagszeile (`inner_block`); ein Klick darauf klappt
  die Karte auf bzw. zu. Die Daten lädt die Shell `PickHelper.matchup_card/5` erst beim
  ersten Aufklappen (`assign_async`) und nur neu, wenn sich Champion, Gegner, Rolle oder
  Art ändern.
  """
  use ElixirLolCodeWeb, :live_component

  alias ElixirLolCode.PickHelper
  alias ElixirLolCodeWeb.{DDragon, MetaComponents}

  @impl true
  def mount(socket), do: {:ok, assign(socket, open?: false, loaded_key: nil, card: nil)}

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)
    key = card_key(socket.assigns)

    socket =
      if socket.assigns.loaded_key not in [nil, key],
        do: assign(socket, loaded_key: nil, card: nil, open?: false),
        else: socket

    {:ok, socket}
  end

  @impl true
  def handle_event("toggle", _params, %{assigns: %{open?: true}} = socket),
    do: {:noreply, assign(socket, :open?, false)}

  def handle_event("toggle", _params, socket) do
    key = card_key(socket.assigns)
    socket = assign(socket, :open?, true)

    if socket.assigns.loaded_key == key do
      {:noreply, socket}
    else
      %{puuid: puuid, champion: champion, opponent: opponent, role: role, kind: kind} =
        socket.assigns

      {:noreply,
       socket
       |> assign(:loaded_key, key)
       |> assign_async(
         :card,
         fn ->
           {:ok, %{card: PickHelper.matchup_card(puuid, champion, opponent, role, kind: kind)}}
         end,
         reset: true
       )}
    end
  end

  defp card_key(assigns),
    do: {assigns.puuid, assigns.champion, assigns.opponent, assigns.role, assigns.kind}

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} data-open={to_string(@open?)}>
      <div
        role="button"
        tabindex="0"
        phx-click="toggle"
        phx-target={@myself}
        aria-expanded={to_string(@open?)}
        title={if @open?, do: "Matchup-Karte zuklappen", else: "Matchup-Karte aufklappen"}
        class="cursor-pointer"
      >
        {render_slot(@inner_block)}
      </div>
      <div :if={@open? && @card} id={"#{@id}-body"} class="mt-2">
        <.async_result :let={loaded} assign={@card}>
          <:loading>
            <p class="text-xs text-slate-500">Lade Matchup-Karte…</p>
          </:loading>
          <:failed>
            <p class="text-xs text-rose-400">Matchup-Karte konnte nicht geladen werden.</p>
          </:failed>
          <.card
            id={"#{@id}-card"}
            card={loaded.card}
            version={loaded.version}
            names={@names}
            notes_path={@notes_path}
            games_path={@games_path}
          />
        </.async_result>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :card, :any, required: true, doc: "`PickHelper.MatchupCard`"
  attr :version, :string, required: true
  attr :names, :map, default: %{}
  attr :notes_path, :string, required: true
  attr :games_path, :string, required: true

  @doc "Inhalt der Matchup-Karte (kompakt, für schmale Spalten)."
  def card(assigns) do
    assigns =
      assign(assigns,
        champion_name: name(assigns.names, assigns.card.champion),
        opponent_name: name(assigns.names, assigns.card.opponent),
        note: List.first(assigns.card.notes),
        note_href:
          assigns.notes_path <>
            "?" <>
            URI.encode_query(champion: assigns.card.champion, opponent: assigns.card.opponent)
      )

    ~H"""
    <div
      id={@id}
      class="space-y-3 rounded-xl border border-slate-700 bg-slate-900/80 p-3 text-xs text-slate-300"
    >
      <section>
        <h4 class="mb-1 font-semibold uppercase tracking-wide text-slate-500">
          {@champion_name} vs. {@opponent_name} – warum?
        </h4>
        <ul class="list-disc space-y-0.5 pl-4">
          <li :for={reason <- @card.reasons}>{reason}</li>
        </ul>
      </section>

      <section id={"#{@id}-note"}>
        <div class="mb-1 flex items-baseline justify-between gap-2">
          <h4 class="font-semibold uppercase tracking-wide text-slate-500">Deine Notiz</h4>
          <.link href={@note_href} class="text-emerald-400 hover:text-emerald-300">
            {if @note, do: "Notiz bearbeiten", else: "Notiz anlegen"}
          </.link>
        </div>
        <p :if={@note} class="whitespace-pre-line text-slate-200">{@note.text}</p>
        <p :if={!@note} class="text-slate-500">Noch keine Notiz zu diesem Matchup.</p>
      </section>

      <section :if={@card.build} id={"#{@id}-build"}>
        <h4 class="mb-1 font-semibold uppercase tracking-wide text-slate-500">Kern-Build</h4>
        <div class="flex items-center gap-2">
          <img
            :for={{item, item_name} <- Enum.zip(@card.build.items, item_names(@card.build))}
            src={DDragon.item_icon_url(@version, item)}
            alt={item_name}
            title={item_name}
            data-item={item}
            class="h-8 w-8 rounded bg-slate-800"
          />
          <span class="text-slate-400">{build_text(@card.build, @opponent_name, @card.role)}</span>
        </div>
      </section>

      <section id={"#{@id}-lane"}>
        <h4 class="mb-1 font-semibold uppercase tracking-wide text-slate-500">Lane-Phase</h4>
        <table class="w-full tabular-nums">
          <thead class="text-slate-500">
            <tr>
              <th class="text-left font-normal"></th>
              <th class="text-right font-normal">Gold @15</th>
              <th class="text-right font-normal">CS @10</th>
            </tr>
          </thead>
          <tbody>
            <tr>
              <td>Du</td>
              <td class="text-right">{lane_value(@card.lane.own, :gold_15)}</td>
              <td class="text-right">{lane_value(@card.lane.own, :cs_10)}</td>
            </tr>
            <tr>
              <td>Meta</td>
              <td class="text-right">{lane_value(@card.lane.meta, :gold_15)}</td>
              <td class="text-right">{lane_value(@card.lane.meta, :cs_10)}</td>
            </tr>
          </tbody>
        </table>
      </section>

      <section id={"#{@id}-games"}>
        <h4 class="mb-1 font-semibold uppercase tracking-wide text-slate-500">
          Letzte Spiele im Matchup
        </h4>
        <p :if={@card.recent == []} class="text-slate-500">Noch kein Spiel in diesem Matchup.</p>
        <ul :if={@card.recent != []} class="space-y-1">
          <li :for={game <- @card.recent} class="flex items-center justify-between gap-2">
            <span>
              <span class={[
                "inline-block w-5 font-semibold",
                if(game.win, do: "text-emerald-400", else: "text-rose-400")
              ]}>
                {if game.win, do: "S", else: "N"}
              </span>
              <span class="text-slate-400">{date(game.started_at)}</span>
              <span class="tabular-nums">{game.kills}/{game.deaths}/{game.assists}</span>
              <span :if={game.gold_diff_at_15} class="tabular-nums text-slate-400">
                · {signed(game.gold_diff_at_15)} Gold @15
              </span>
            </span>
            <.link
              navigate={@games_path <> "/" <> URI.encode(game.match_id)}
              class="text-emerald-400 hover:text-emerald-300"
            >
              Auswertung
            </.link>
          </li>
        </ul>
      </section>

      <section :if={@card.deaths.deaths > 0} id={"#{@id}-deaths"}>
        <h4 class="mb-1 font-semibold uppercase tracking-wide text-slate-500">
          Tode gegen {@opponent_name}
        </h4>
        <p :if={@card.deaths.pattern}>{@card.deaths.pattern}</p>
        <p :if={!@card.deaths.pattern} class="text-slate-500">
          Noch kein Muster ({@card.deaths.deaths} Tode in {@card.deaths.games} Spielen, Muster ab 10 Toden).
        </p>
      </section>
    </div>
    """
  end

  defp build_text(%{source: source, games: games, win_rate: rate}, opponent, role) do
    stats = "#{games} Spiele" <> if(is_number(rate), do: ", #{round(rate)} %", else: "")

    case source do
      :own_matchup -> "Dein bewährter Kern gegen #{opponent} (#{stats})"
      :own -> "Dein bewährter Kern in der Rolle #{MetaComponents.role_label(role)} (#{stats})"
      :meta_matchup -> "Meta-Kern gegen #{opponent} (#{stats})"
      :meta -> "Meta-Kern allgemein (#{stats})"
    end
  end

  defp lane_value(nil, _key), do: "–"

  defp lane_value(lane, :gold_15) do
    case lane.gold_15 do
      nil -> "–"
      value -> "#{signed(value)} (#{lane.gold_15_games})"
    end
  end

  defp lane_value(lane, :cs_10) do
    case lane.cs_10 do
      nil -> "–"
      value -> "#{signed(value)} (#{lane.cs_10_games})"
    end
  end

  defp signed(value) when is_float(value),
    do:
      sign(value) <>
        (value |> abs() |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ","))

  defp signed(value) when is_integer(value), do: sign(value) <> Integer.to_string(abs(value))

  defp sign(value) when value > 0, do: "+"
  defp sign(value) when value < 0, do: "−"
  defp sign(_value), do: "±"

  defp date(%DateTime{} = at), do: Calendar.strftime(at, "%d.%m.")
  defp date(_at), do: ""

  defp name(names, id), do: Map.get(names, id, id)

  defp item_names(build),
    do: Map.get(build, :item_names) || Enum.map(build.items, &"Item #{&1}")
end
