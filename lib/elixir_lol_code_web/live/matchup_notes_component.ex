defmodule ElixirLolCodeWeb.MatchupNotesComponent do
  @moduledoc """
  Eigene Notizen zu einem Matchup, eingebettet dort, wo das Matchup gezeigt wird
  (Champion-Auswahl, Live-Spiel, Zweitbildschirm).

  Zeigt die passenden Notizen (`Notes.select/3`: exaktes Matchup > Gegner allgemein > eigener
  Champion allgemein) und ein kleines Feld „Notiz bearbeiten“ für die spezifischste Notiz
  (`Notes.edit_key/2`). Ohne eigenen Champion und Gegner wird nichts angezeigt.

  Attribute: `id`, `puuid` (`nil` = Spieler nicht getrackt → nichts), `champion`, `opponent`
  (Data-Dragon-IDs oder `nil`), `version`, optional `notes_path` (Link zur Notizseite) und
  `size` (`:normal` | `:large` für den Zweitbildschirm).

  Lädt die Notizen nur beim ersten Rendern bzw. bei neuer PUUID (eine kleine lokale Abfrage),
  danach nach jedem Speichern/Löschen.
  """
  use ElixirLolCodeWeb, :live_component

  alias ElixirLolCode.{Champions, LiveCompanion, Notes}
  alias ElixirLolCode.LiveClient.Snapshot
  alias ElixirLolCode.Notes.Note

  @doc """
  `{champion, opponent}` aus einem Live-Client-Snapshot (Lane-Gegner laut Client-Rolle, sonst
  der Champion `fallback`), `nil` ohne Spiel.
  """
  @spec snapshot_matchup(Snapshot.t() | nil, String.t() | nil) ::
          {String.t() | nil, String.t() | nil} | nil
  def snapshot_matchup(%Snapshot{me: %{champion_id: champion}} = snapshot, fallback) do
    case LiveCompanion.lane_opponent(snapshot, fallback) do
      {%{champion_id: opponent}, _basis} -> {champion, opponent}
      nil -> {champion, nil}
    end
  end

  def snapshot_matchup(_snapshot, _fallback), do: nil
  alias ElixirLolCodeWeb.NotesComponents

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       notes: [],
       loaded_for: nil,
       names: %{},
       editing: false,
       confirming: false,
       draft: "",
       error: nil,
       notes_path: nil,
       size: :normal
     )}
  end

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)
    puuid = socket.assigns[:puuid]
    key = Notes.edit_key(socket.assigns[:champion], socket.assigns[:opponent])

    socket =
      if is_binary(puuid) and socket.assigns.loaded_for != puuid do
        assign(socket, notes: Notes.list(puuid), loaded_for: puuid, names: Champions.names())
      else
        socket
      end

    # Neues Matchup (z. B. anderer Hover in der Champion-Auswahl) → Bearbeiten beenden.
    socket =
      if socket.assigns[:edit_key] != key,
        do: assign(socket, edit_key: key, editing: false, confirming: false, error: nil),
        else: socket

    {:ok, socket}
  end

  @impl true
  def handle_event("edit", _params, socket) do
    {:noreply, assign(socket, editing: true, draft: current_text(socket.assigns), error: nil)}
  end

  def handle_event("cancel", _params, socket),
    do: {:noreply, assign(socket, editing: false, confirming: false, error: nil)}

  def handle_event("confirm_delete", _params, socket),
    do: {:noreply, assign(socket, confirming: true)}

  def handle_event("save", %{"text" => text}, socket) do
    %{puuid: puuid, edit_key: {champion, opponent}} = socket.assigns
    attrs = %{"champion" => champion, "opponent" => opponent, "text" => text}

    case Notes.save(puuid, attrs) do
      {:ok, _note} ->
        {:noreply, assign(socket, notes: Notes.list(puuid), editing: false, error: nil)}

      {:error, reason} ->
        {:noreply, assign(socket, draft: text, error: NotesComponents.error_text(reason))}
    end
  end

  def handle_event("delete", _params, socket) do
    %{puuid: puuid, edit_key: {champion, opponent}, notes: notes} = socket.assigns

    case Notes.find(notes, champion, opponent) do
      nil -> :ok
      note -> Notes.delete(puuid, note.id)
    end

    {:noreply,
     assign(socket, notes: Notes.list(puuid), editing: false, confirming: false, error: nil)}
  end

  defp current_text(%{notes: notes, edit_key: {champion, opponent}}) do
    case Notes.find(notes, champion, opponent) do
      nil -> ""
      note -> note.text
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign_new(:champion, fn -> nil end)
      |> assign_new(:opponent, fn -> nil end)
      |> assign_new(:puuid, fn -> nil end)
      |> assign(:visible?, is_binary(assigns[:puuid]) and assigns[:edit_key] != nil)

    assigns =
      if assigns.visible? do
        {champion, opponent} = assigns.edit_key

        assign(assigns,
          shown: Notes.select(assigns.notes, assigns.champion, assigns.opponent),
          target: Notes.find(assigns.notes, champion, opponent),
          target_title: target_title(assigns.edit_key, assigns.names)
        )
      else
        assigns
      end

    ~H"""
    <section
      id={@id}
      data-champion={@champion}
      data-opponent={@opponent}
      class={[
        "rounded-2xl border border-amber-500/30 bg-slate-900/70 p-4",
        !@visible? && "hidden"
      ]}
    >
      <%= if @visible? do %>
        <div class="flex flex-wrap items-center justify-between gap-2">
          <h2 class={[
            "font-semibold uppercase tracking-wider text-amber-300",
            if(@size == :large, do: "text-base", else: "text-sm")
          ]}>
            Deine Notizen
          </h2>
          <div class="flex items-center gap-3 text-sm">
            <button
              :if={!@editing}
              type="button"
              id={"#{@id}-edit"}
              phx-click="edit"
              phx-target={@myself}
              class="rounded-lg border border-slate-700 px-2 py-1 text-slate-300 hover:border-amber-400 hover:text-amber-200"
            >
              <.icon name="hero-pencil-square" class="h-4 w-4" /> Notiz bearbeiten
            </button>
            <.link
              :if={@notes_path}
              navigate={@notes_path}
              class="text-slate-400 hover:text-slate-200"
            >
              Alle Notizen →
            </.link>
          </div>
        </div>

        <p :if={@shown == [] and !@editing} id={"#{@id}-empty"} class="mt-2 text-sm text-slate-500">
          Noch keine Notiz zu {@target_title}.
        </p>

        <div :if={@shown != []} class="mt-3 space-y-2">
          <NotesComponents.note_card
            :for={note <- @shown}
            note={note}
            names={@names}
            version={@version}
            size={@size}
            prefix={"#{@id}-note"}
          />
        </div>

        <.form
          :if={@editing}
          for={%{}}
          id={"#{@id}-form"}
          phx-submit="save"
          phx-target={@myself}
          class="mt-3 space-y-2"
        >
          <label for={"#{@id}-text"} class="block text-sm text-slate-400">
            Notiz zu {@target_title}
          </label>
          <textarea
            id={"#{@id}-text"}
            name="text"
            rows="4"
            maxlength={Notes.max_length()}
            class="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100 focus:border-amber-400 focus:ring-amber-400"
          >{@draft}</textarea>
          <p :if={@error} id={"#{@id}-error"} class="text-sm text-rose-400">{@error}</p>
          <div class="flex flex-wrap gap-2">
            <button
              type="submit"
              class="rounded-lg bg-amber-400 px-3 py-1.5 text-sm font-semibold text-slate-950 hover:bg-amber-300"
            >
              Speichern
            </button>
            <button
              type="button"
              phx-click="cancel"
              phx-target={@myself}
              class="rounded-lg px-3 py-1.5 text-sm text-slate-400 hover:text-slate-200"
            >
              Abbrechen
            </button>
            <button
              :if={@target && !@confirming}
              type="button"
              id={"#{@id}-delete"}
              phx-click="confirm_delete"
              phx-target={@myself}
              class="ml-auto rounded-lg px-3 py-1.5 text-sm text-rose-400 hover:text-rose-300"
            >
              Löschen
            </button>
            <span :if={@target && @confirming} class="ml-auto flex items-center gap-2 text-sm">
              <span class="text-rose-300">Wirklich löschen?</span>
              <button
                type="button"
                id={"#{@id}-delete-confirm"}
                phx-click="delete"
                phx-target={@myself}
                class="rounded-lg bg-rose-500 px-2 py-1 font-semibold text-slate-950 hover:bg-rose-400"
              >
                Ja, löschen
              </button>
            </span>
          </div>
        </.form>
      <% end %>
    </section>
    """
  end

  defp target_title({champion, opponent}, names) do
    Notes.title(%Note{puuid: "", text: "", champion: champion, opponent: opponent}, names)
  end
end
