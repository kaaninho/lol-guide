defmodule ElixirLolCodeWeb.NotesLive do
  @moduledoc """
  Persönliche Matchup-Notizen eines getrackten Spielers (`/summoners/:platform/:riot_id/notes`):
  Liste aller Notizen (filterbar nach Champion, `?filter=`), Neu/Bearbeiten/Löschen (mit
  Bestätigung). Champion-Auswahl per Liste plus Icon-Schnellauswahl (meistgespielte eigene
  Champions, häufigste Lane-Gegner).

  `?champion=…&opponent=…` öffnet das Formular direkt für dieses Matchup (Link aus den
  Erkenntnissen); gibt es schon eine Notiz, wird sie bearbeitet.
  """
  use ElixirLolCodeWeb, :live_view

  alias ElixirLolCode.{Champions, Notes}
  alias ElixirLolCodeWeb.{DDragon, NotesComponents, SummonerPath}

  @empty_form %{"champion" => "", "opponent" => "", "text" => ""}

  @impl true
  def mount(%{"platform" => platform, "riot_id" => slug}, _session, socket) do
    riot_id = SummonerPath.from_slug(slug)

    socket =
      socket
      |> assign(:page_title, "Notizen · #{riot_id}")
      |> assign(:riot_id, riot_id)
      |> assign(:platform, platform)
      |> assign(:slug, slug)
      |> assign(:version, DDragon.default_version())
      |> assign(:names, Champions.names())
      |> assign(:filter, nil)
      |> assign(:confirm_delete, nil)
      |> close_form()

    case Notes.find_player(riot_id, platform) do
      {:ok, player} ->
        {:ok,
         socket
         |> assign(:player, player)
         |> assign(:notes, Notes.list(player.puuid))
         |> assign(:quick_picks, Notes.quick_picks(player.puuid))}

      {:error, _reason} ->
        {:ok,
         assign(socket, player: nil, notes: [], quick_picks: %{champions: [], opponents: []})}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = assign(socket, :filter, blank(params["filter"]))

    champion = blank(params["champion"])
    opponent = blank(params["opponent"])

    socket =
      if socket.assigns.player && (champion || opponent) do
        open_for_key(socket, champion, opponent)
      else
        socket
      end

    {:noreply, socket}
  end

  defp blank(value) when value in [nil, ""], do: nil
  defp blank(value), do: value

  # -- Events -------------------------------------------------------------------

  @impl true
  def handle_event("filter", %{"filter" => filter}, socket) do
    {:noreply, push_patch(socket, to: notes_path(socket.assigns, blank(filter)))}
  end

  def handle_event("new", _params, socket) do
    {:noreply,
     socket
     |> close_form()
     |> assign(
       form_open?: true,
       form: Map.put(@empty_form, "champion", socket.assigns.filter || "")
     )}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    case find_note(socket, id) do
      nil -> {:noreply, socket}
      note -> {:noreply, open_note(socket, note)}
    end
  end

  def handle_event("form_change", %{"note" => params}, socket) do
    {:noreply,
     change_form(socket, Map.merge(socket.assigns.form, Map.take(params, Map.keys(@empty_form))))}
  end

  def handle_event("pick", %{"field" => field, "champion" => champion}, socket)
      when field in ["champion", "opponent"] do
    {:noreply, change_form(socket, Map.put(socket.assigns.form, field, champion))}
  end

  def handle_event("save", %{"note" => params}, socket) do
    %{player: player, editing_id: editing_id} = socket.assigns

    case Notes.save(player.puuid, params, replaces: editing_id) do
      {:ok, _note} ->
        {:noreply,
         socket
         |> assign(:notes, Notes.list(player.puuid))
         |> close_form()
         |> put_flash(:info, "Notiz gespeichert.")}

      {:error, reason} ->
        {:noreply,
         assign(socket,
           form: Map.merge(socket.assigns.form, Map.take(params, Map.keys(@empty_form))),
           form_error: NotesComponents.error_text(reason)
         )}
    end
  end

  def handle_event("cancel", _params, socket), do: {:noreply, close_form(socket)}

  def handle_event("delete", %{"id" => id}, socket) do
    case find_note(socket, id) do
      nil -> {:noreply, socket}
      note -> {:noreply, assign(socket, :confirm_delete, note.id)}
    end
  end

  def handle_event("cancel_delete", _params, socket),
    do: {:noreply, assign(socket, :confirm_delete, nil)}

  def handle_event("delete_confirmed", %{"id" => id}, socket) do
    %{player: player} = socket.assigns

    socket =
      case find_note(socket, id) do
        nil ->
          socket

        note ->
          :ok = Notes.delete(player.puuid, note.id)

          socket
          |> assign(:notes, Notes.list(player.puuid))
          |> then(&if(&1.assigns.editing_id == note.id, do: close_form(&1), else: &1))
          |> put_flash(:info, "Notiz gelöscht.")
      end

    {:noreply, assign(socket, :confirm_delete, nil)}
  end

  # -- Formular-Zustand -----------------------------------------------------------

  defp close_form(socket) do
    assign(socket,
      form_open?: false,
      form: @empty_form,
      editing_id: nil,
      form_error: nil,
      loaded_text: "",
      origin_text: ""
    )
  end

  defp open_note(socket, note) do
    assign(socket,
      form_open?: true,
      form: %{
        "champion" => note.champion || "",
        "opponent" => note.opponent || "",
        "text" => note.text
      },
      editing_id: note.id,
      form_error: nil,
      loaded_text: note.text,
      origin_text: note.text
    )
  end

  defp open_for_key(socket, champion, opponent) do
    case Notes.find(socket.assigns.notes, champion, opponent) do
      nil ->
        socket
        |> close_form()
        |> assign(
          form_open?: true,
          form: %{"champion" => champion || "", "opponent" => opponent || "", "text" => ""}
        )

      note ->
        open_note(socket, note)
    end
  end

  # Neue Champion-Kombination, Text noch nicht selbst geändert: vorhandene Notiz zu diesen
  # Champions übernehmen, sonst zurück zum Ausgangstext (bearbeitete Notiz bzw. leer).
  defp change_form(socket, form) do
    %{notes: notes, form: old, loaded_text: loaded, origin_text: origin} = socket.assigns
    key_changed? = {form["champion"], form["opponent"]} != {old["champion"], old["opponent"]}

    if key_changed? and form["text"] in ["", loaded] do
      text =
        case Notes.find(notes, form["champion"], form["opponent"]) do
          nil -> origin
          existing -> existing.text
        end

      assign(socket, form: Map.put(form, "text", text), loaded_text: text, form_error: nil)
    else
      assign(socket, form: form, form_error: nil)
    end
  end

  defp find_note(socket, id) do
    case Integer.parse(to_string(id)) do
      {int, ""} -> Enum.find(socket.assigns.notes, &(&1.id == int))
      _ -> nil
    end
  end

  defp notes_path(assigns, nil), do: ~p"/summoners/#{assigns.platform}/#{assigns.slug}/notes"

  defp notes_path(assigns, filter),
    do: ~p"/summoners/#{assigns.platform}/#{assigns.slug}/notes?#{%{filter: filter}}"

  defp champion_options(names, form, notes, quick_picks) do
    ids =
      Map.keys(names) ++
        quick_picks.champions ++
        quick_picks.opponents ++
        Notes.champions(notes) ++
        Enum.reject([form["champion"], form["opponent"]], &(&1 in [nil, ""]))

    Champions.select_options(names, Enum.uniq(ids))
  end

  # -- Darstellung ------------------------------------------------------------------

  @impl true
  def render(%{player: nil} = assigns) do
    ~H"""
    <div
      id="notes-error"
      class="mx-auto mt-10 max-w-lg rounded-2xl border border-slate-800 bg-slate-900/70 p-6 text-center"
    >
      <h1 class="text-lg font-semibold text-slate-100">Spieler nicht gespeichert</h1>
      <p class="mt-2 text-sm text-slate-400">
        {@riot_id} ist nicht getrackt – suche ihn zuerst, dann kannst du Notizen anlegen.
      </p>
    </div>
    """
  end

  def render(assigns) do
    assigns =
      assigns
      |> assign(:shown, Notes.filter(assigns.notes, assigns.filter))
      |> assign(
        :filter_options,
        Champions.select_options(assigns.names, Notes.champions(assigns.notes))
      )
      |> assign(
        :options,
        champion_options(assigns.names, assigns.form, assigns.notes, assigns.quick_picks)
      )

    ~H"""
    <div id="notes-page" class="space-y-4">
      <header class="flex flex-wrap items-end justify-between gap-3">
        <div class="min-w-0">
          <p class="text-sm text-slate-400">Notizen</p>
          <h1 class="truncate text-2xl font-bold text-slate-100">{@riot_id}</h1>
          <p class="mt-1 text-sm text-slate-500">
            Eigene Hinweise je Matchup, gegen einen Champion oder zu deinem Champion – erscheinen
            automatisch in Champion-Auswahl, Live-Spiel und Zweitbildschirm.
          </p>
        </div>
        <button
          :if={!@form_open?}
          type="button"
          id="notes-new"
          phx-click="new"
          class="rounded-lg bg-amber-400 px-4 py-2 text-sm font-semibold text-slate-950 hover:bg-amber-300"
        >
          <.icon name="hero-plus" class="h-4 w-4" /> Neue Notiz
        </button>
      </header>

      <.note_form
        :if={@form_open?}
        form={@form}
        editing_id={@editing_id}
        existing={Notes.find(@notes, @form["champion"], @form["opponent"])}
        error={@form_error}
        options={@options}
        quick_picks={@quick_picks}
        names={@names}
        version={@version}
      />

      <section class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4">
        <div class="flex flex-wrap items-center justify-between gap-3">
          <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
            Alle Notizen <span class="text-slate-500">({length(@shown)})</span>
          </h2>
          <form
            :if={@notes != []}
            id="notes-filter"
            phx-change="filter"
            class="flex items-center gap-2"
          >
            <label for="notes-filter-champion" class="text-sm text-slate-400">Champion</label>
            <select
              id="notes-filter-champion"
              name="filter"
              class="rounded-lg border border-slate-700 bg-slate-900 py-1 pl-2 pr-7 text-sm text-slate-100"
            >
              <option value="">Alle</option>
              {Phoenix.HTML.Form.options_for_select(@filter_options, @filter)}
            </select>
          </form>
        </div>

        <p :if={@notes == []} id="notes-empty" class="mt-3 text-sm text-slate-500">
          Noch keine Notizen. Lege z. B. „Yasuo vs. Veigar: Käfig abwarten, erst nach E reingehen“ an.
        </p>
        <p :if={@notes != [] and @shown == []} class="mt-3 text-sm text-slate-500">
          Keine Notizen zu diesem Champion.
        </p>

        <div id="notes-list" class="mt-3 grid gap-3 md:grid-cols-2">
          <NotesComponents.note_card
            :for={note <- @shown}
            note={note}
            names={@names}
            version={@version}
          >
            <:actions>
              <%= if @confirm_delete == note.id do %>
                <span class="flex items-center gap-2 text-xs">
                  <span class="text-rose-300">Wirklich löschen?</span>
                  <button
                    type="button"
                    id={"note-#{note.id}-delete-confirm"}
                    phx-click="delete_confirmed"
                    phx-value-id={note.id}
                    class="rounded bg-rose-500 px-2 py-1 font-semibold text-slate-950 hover:bg-rose-400"
                  >
                    Ja
                  </button>
                  <button
                    type="button"
                    phx-click="cancel_delete"
                    class="text-slate-400 hover:text-slate-200"
                  >
                    Nein
                  </button>
                </span>
              <% else %>
                <button
                  type="button"
                  id={"note-#{note.id}-edit"}
                  phx-click="edit"
                  phx-value-id={note.id}
                  title="Bearbeiten"
                  class="rounded p-1 text-slate-400 hover:text-amber-300"
                >
                  <.icon name="hero-pencil-square" class="h-5 w-5" />
                </button>
                <button
                  type="button"
                  id={"note-#{note.id}-delete"}
                  phx-click="delete"
                  phx-value-id={note.id}
                  title="Löschen"
                  class="rounded p-1 text-slate-400 hover:text-rose-400"
                >
                  <.icon name="hero-trash" class="h-5 w-5" />
                </button>
              <% end %>
            </:actions>
          </NotesComponents.note_card>
        </div>
      </section>
    </div>
    """
  end

  attr :form, :map, required: true
  attr :editing_id, :any, required: true
  attr :existing, :any, default: nil, doc: "vorhandene Notiz zu den gewählten Champions"
  attr :error, :string, default: nil
  attr :options, :list, required: true
  attr :quick_picks, :map, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true

  defp note_form(assigns) do
    ~H"""
    <section
      id="note-form-panel"
      class="rounded-2xl border border-amber-500/40 bg-slate-900/70 p-4"
    >
      <h2 class="text-sm font-semibold uppercase tracking-wider text-amber-300">
        {if @editing_id || @existing, do: "Notiz bearbeiten", else: "Neue Notiz"}
      </h2>
      <p
        :if={@existing && @existing.id != @editing_id}
        id="note-form-existing"
        class="mt-1 text-xs text-amber-200/80"
      >
        Zu diesen Champions gibt es schon eine Notiz – Speichern ersetzt ihren Text.
      </p>

      <form id="note-form" phx-change="form_change" phx-submit="save" class="mt-3 space-y-4">
        <div class="grid gap-4 md:grid-cols-2">
          <.champion_field
            field="champion"
            label="Dein Champion"
            value={@form["champion"]}
            options={@options}
            quick={@quick_picks.champions}
            names={@names}
            version={@version}
          />
          <.champion_field
            field="opponent"
            label="Lane-Gegner"
            value={@form["opponent"]}
            options={@options}
            quick={@quick_picks.opponents}
            names={@names}
            version={@version}
          />
        </div>
        <p class="text-xs text-slate-500">
          Beide gewählt = Notiz zum Matchup; nur Gegner = gegen ihn allgemein; nur dein Champion =
          zu deinem Champion allgemein.
        </p>

        <div>
          <label for="note-text" class="block text-sm text-slate-400">Notiz</label>
          <textarea
            id="note-text"
            name="note[text]"
            rows="5"
            maxlength={Notes.max_length()}
            phx-debounce="300"
            class="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100 focus:border-amber-400 focus:ring-amber-400"
          >{@form["text"]}</textarea>
          <p class="mt-1 text-right text-xs tabular-nums text-slate-500">
            {String.length(@form["text"] || "")} / {Notes.max_length()}
          </p>
        </div>

        <p :if={@error} id="note-form-error" class="text-sm text-rose-400">{@error}</p>

        <div class="flex gap-2">
          <button
            type="submit"
            class="rounded-lg bg-amber-400 px-4 py-2 text-sm font-semibold text-slate-950 hover:bg-amber-300"
          >
            Speichern
          </button>
          <button
            type="button"
            phx-click="cancel"
            class="rounded-lg px-4 py-2 text-sm text-slate-400 hover:text-slate-200"
          >
            Abbrechen
          </button>
        </div>
      </form>
    </section>
    """
  end

  attr :field, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: ""
  attr :options, :list, required: true
  attr :quick, :list, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true

  defp champion_field(assigns) do
    assigns = assign(assigns, :selected, blank(assigns.value))

    ~H"""
    <div id={"note-#{@field}-field"}>
      <label for={"note-#{@field}"} class="block text-sm text-slate-400">{@label}</label>
      <div class="mt-1 flex items-center gap-2">
        <NotesComponents.champion_icon
          id={@selected}
          names={@names}
          version={@version}
          class="h-10 w-10"
        />
        <select
          id={"note-#{@field}"}
          name={"note[#{@field}]"}
          class="min-w-0 flex-1 rounded-lg border border-slate-700 bg-slate-900 py-1.5 pl-2 pr-7 text-sm text-slate-100"
        >
          <option value="">– keiner –</option>
          {Phoenix.HTML.Form.options_for_select(@options, @value)}
        </select>
      </div>
      <div :if={@quick != []} class="mt-2 flex flex-wrap gap-1">
        <button
          :for={id <- @quick}
          type="button"
          id={"note-#{@field}-pick-#{id}"}
          phx-click="pick"
          phx-value-field={@field}
          phx-value-champion={id}
          title={Champions.display_name(@names, id)}
          class={[
            "rounded-lg p-0.5 ring-2 transition",
            if(@selected == id, do: "ring-amber-400", else: "ring-transparent hover:ring-slate-600")
          ]}
        >
          <NotesComponents.champion_icon id={id} names={@names} version={@version} class="h-8 w-8" />
        </button>
      </div>
    </div>
    """
  end
end
