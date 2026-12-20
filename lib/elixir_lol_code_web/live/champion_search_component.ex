defmodule ElixirLolCodeWeb.ChampionSearchComponent do
  @moduledoc """
  Champion-Auswahl als Suchfeld mit Vorschlagsliste (Combobox), wiederverwendbar.

  Tippen filtert serverseitig (`phx-change` mit `phx-debounce`, Logik pur in
  `Champions.search/4`), Vorschläge mit Icon; Pfeil hoch/runter wählt einen Vorschlag aus,
  Enter übernimmt ihn, Escape schließt die Liste, Klick übernimmt direkt. Leeres Feld zeigt
  die ersten `ids` (z. B. häufigste eigene Gegner zuerst, siehe `Champions.search_ids/2`).

  Die Auswahl meldet die Komponente an die LiveView als
  `{:champion_search, id, champion_id | nil}` (`nil` = Auswahl entfernt).

  Attribute: `id`, `names` (`%{id => Anzeigename}`), `ids` (Reihenfolge), `selected`
  (Champion-ID oder `nil`/`""`), `version` (Data Dragon), optional `label`, `placeholder`,
  `limit`.
  """
  use ElixirLolCodeWeb, :live_component

  alias ElixirLolCode.Champions
  alias ElixirLolCodeWeb.DDragon
  alias Phoenix.LiveView.JS

  @limit 8

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       query: "",
       open?: false,
       active: 0,
       generation: 0,
       results: [],
       label: "Champion",
       placeholder: "Champion suchen…",
       limit: @limit,
       selected: nil
     )}
  end

  @impl true
  def update(assigns, socket), do: {:ok, socket |> assign(assigns) |> refresh()}

  @impl true
  def handle_event("search", %{"q" => query}, socket) do
    {:noreply, socket |> assign(query: query, open?: true, active: 0) |> refresh()}
  end

  def handle_event("open", _params, socket), do: {:noreply, assign(socket, :open?, true)}
  def handle_event("close", _params, socket), do: {:noreply, assign(socket, :open?, false)}

  def handle_event("key", %{"key" => key} = params, socket)
      when key in ["ArrowDown", "ArrowUp"] do
    socket = sync_query(socket, params)
    last = max(length(socket.assigns.results) - 1, 0)

    active =
      cond do
        not socket.assigns.open? -> 0
        key == "ArrowDown" -> min(socket.assigns.active + 1, last)
        true -> max(socket.assigns.active - 1, 0)
      end

    {:noreply, assign(socket, open?: true, active: active)}
  end

  def handle_event("key", %{"key" => "Escape"}, socket),
    do: {:noreply, assign(socket, open?: false, active: 0)}

  def handle_event("key", _params, socket), do: {:noreply, socket}

  # Klick auf einen Vorschlag.
  def handle_event("choose", %{"champion" => champion}, socket) when champion != "",
    do: {:noreply, select(socket, champion)}

  # Enter im Suchfeld: markierten Vorschlag übernehmen (Suchtext ggf. noch nicht übertragen).
  def handle_event("choose", params, socket) do
    socket = sync_query(socket, params)

    case Enum.at(socket.assigns.results, socket.assigns.active) do
      %{id: champion} -> {:noreply, select(socket, champion)}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("clear", _params, socket), do: {:noreply, select(socket, nil)}

  defp sync_query(socket, %{"q" => query}) when query != socket.assigns.query,
    do: socket |> assign(query: query, active: 0) |> refresh()

  defp sync_query(socket, %{"value" => query}) when query != socket.assigns.query,
    do: socket |> assign(query: query, active: 0) |> refresh()

  defp sync_query(socket, _params), do: socket

  defp select(socket, champion) do
    send(self(), {:champion_search, socket.assigns.id, champion})

    socket
    |> assign(query: "", open?: false, active: 0, generation: socket.assigns.generation + 1)
    |> refresh()
  end

  defp refresh(socket) do
    %{names: names, ids: ids, query: query, limit: limit} = socket.assigns
    assign(socket, :results, Champions.search(names, ids, query, limit))
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        selected_name:
          if(assigns.selected not in [nil, ""],
            do: Champions.display_name(assigns.names, assigns.selected)
          ),
        input_id: "#{assigns.id}-input-#{assigns.generation}",
        active_id:
          case Enum.at(assigns.results, assigns.active) do
            %{id: champion} when assigns.open? -> "#{assigns.id}-option-#{champion}"
            _ -> nil
          end
      )

    ~H"""
    <div
      id={@id}
      class="relative"
      data-selected={@selected_name && @selected}
      phx-click-away={@open? && JS.push("close", target: @myself)}
    >
      <form
        id={"#{@id}-form"}
        phx-change="search"
        phx-submit="choose"
        phx-target={@myself}
        autocomplete="off"
        class="relative"
      >
        <label for={@input_id} class="sr-only">{@label}</label>
        <img
          :if={@selected_name}
          src={DDragon.champion_icon_url(@version, @selected)}
          alt=""
          class="pointer-events-none absolute left-2 top-1/2 h-6 w-6 -translate-y-1/2 rounded"
        />
        <input
          id={@input_id}
          type="text"
          name="q"
          value={@query}
          placeholder={@selected_name || @placeholder}
          phx-debounce="150"
          phx-keydown="key"
          phx-click="open"
          phx-target={@myself}
          phx-mounted={@generation > 0 && JS.focus()}
          role="combobox"
          aria-autocomplete="list"
          aria-expanded={to_string(@open?)}
          aria-controls={"#{@id}-list"}
          aria-activedescendant={@active_id}
          class={[
            "w-full rounded-lg border border-slate-700 bg-slate-950 py-2 pr-9 text-slate-100 focus:border-emerald-500 focus:ring-emerald-500",
            if(@selected_name, do: "pl-10 placeholder:text-slate-200", else: "pl-3")
          ]}
        />
        <button
          :if={@selected_name}
          id={"#{@id}-clear"}
          type="button"
          phx-click="clear"
          phx-target={@myself}
          title="Auswahl entfernen"
          class="absolute right-2 top-1/2 -translate-y-1/2 text-slate-500 hover:text-slate-200"
        >
          <span class="hero-x-mark h-4 w-4" />
        </button>
      </form>
      <ul
        :if={@open?}
        id={"#{@id}-list"}
        role="listbox"
        class="absolute z-20 mt-1 w-full overflow-hidden rounded-lg border border-slate-700 bg-slate-900 py-1 shadow-xl"
      >
        <li
          :for={{option, index} <- Enum.with_index(@results)}
          id={"#{@id}-option-#{option.id}"}
          role="option"
          aria-selected={to_string(index == @active)}
          data-champion={option.id}
          phx-click="choose"
          phx-value-champion={option.id}
          phx-target={@myself}
          class={[
            "flex cursor-pointer items-center gap-2 px-3 py-1.5 text-sm",
            if(index == @active,
              do: "bg-slate-800 text-emerald-300",
              else: "text-slate-200 hover:bg-slate-800"
            )
          ]}
        >
          <img
            src={DDragon.champion_icon_url(@version, option.id)}
            alt=""
            loading="lazy"
            class="h-6 w-6 rounded"
          />
          <span>{option.name}</span>
        </li>
        <li :if={@results == []} id={"#{@id}-none"} class="px-3 py-2 text-sm text-slate-500">
          Kein Champion gefunden.
        </li>
      </ul>
    </div>
    """
  end
end
