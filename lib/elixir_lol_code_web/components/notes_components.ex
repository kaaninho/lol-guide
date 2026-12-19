defmodule ElixirLolCodeWeb.NotesComponents do
  @moduledoc """
  Darstellung persönlicher Matchup-Notizen (`ElixirLolCode.Notes`): Champion-Icons und
  Notiz-Karten. Genutzt von der Notizseite (`NotesLive`) und dem eingebetteten
  `MatchupNotesComponent` (Champion-Auswahl, Live-Spiel, Zweitbildschirm).
  """
  use ElixirLolCodeWeb, :html

  alias ElixirLolCode.{Champions, Notes}
  alias ElixirLolCodeWeb.DDragon

  @kind_labels %{matchup: "Matchup", opponent: "Gegner allgemein", champion: "Champion allgemein"}

  @doc "Kurzbezeichnung der Notiz-Art."
  @spec kind_label(atom()) :: String.t()
  def kind_label(kind), do: Map.fetch!(@kind_labels, kind)

  @doc "Deutsche Fehlermeldung zu `Notes.save/3`."
  @spec error_text(term()) :: String.t()
  def error_text(:empty_text), do: "Bitte einen Text eingeben."

  def error_text(:too_long),
    do: "Der Text ist zu lang (höchstens #{Notes.max_length()} Zeichen)."

  def error_text(:no_champion), do: "Bitte mindestens einen Champion wählen."
  def error_text(:unknown_champion), do: "Unbekannter Champion."
  def error_text(_other), do: "Notiz konnte nicht gespeichert werden."

  attr :id, :string, default: nil, doc: "Data-Dragon-ID oder `nil`"
  attr :names, :map, required: true
  attr :version, :string, required: true
  attr :class, :string, default: "h-8 w-8"

  @doc "Champion-Icon (Platzhalter ohne Champion)."
  def champion_icon(assigns) do
    assigns = assign(assigns, :label, Champions.display_name(assigns.names, assigns.id))

    ~H"""
    <img
      :if={@id}
      src={DDragon.champion_icon_url(@version, @id)}
      alt={@label}
      title={@label}
      class={[@class, "shrink-0 rounded-lg bg-slate-800"]}
    />
    <span
      :if={!@id}
      class={[
        @class,
        "flex shrink-0 items-center justify-center rounded-lg border border-dashed border-slate-700 text-xs text-slate-600"
      ]}
    >
      –
    </span>
    """
  end

  attr :note, :map, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true
  attr :size, :atom, default: :normal, values: [:normal, :large]
  attr :prefix, :string, default: "note", doc: "Präfix der DOM-ID (eindeutig je Seite)"
  slot :actions

  @doc "Eine Notiz: Icons, Überschrift, Art und Text (Zeilenumbrüche bleiben erhalten)."
  def note_card(assigns) do
    assigns = assign(assigns, :kind, Notes.kind(assigns.note))

    ~H"""
    <article
      id={"#{@prefix}-#{@note.id}"}
      data-kind={@kind}
      class="rounded-xl border border-slate-800 bg-slate-950/50 p-3"
    >
      <div class="flex items-center gap-2">
        <.champion_icon
          :if={@note.champion}
          id={@note.champion}
          names={@names}
          version={@version}
          class={icon_class(@size)}
        />
        <span :if={@kind == :matchup} class="text-xs text-slate-500">vs.</span>
        <.champion_icon
          :if={@note.opponent}
          id={@note.opponent}
          names={@names}
          version={@version}
          class={icon_class(@size)}
        />
        <div class="min-w-0 flex-1">
          <p class={["truncate font-semibold text-slate-100", @size == :large && "text-2xl"]}>
            {Notes.title(@note, @names)}
          </p>
          <p class={["text-xs text-slate-500", @size == :large && "text-sm"]}>
            {kind_label(@kind)}
          </p>
        </div>
        {render_slot(@actions)}
      </div>
      <p class={[
        "mt-2 whitespace-pre-line break-words text-slate-200",
        if(@size == :large, do: "text-2xl leading-snug", else: "text-sm")
      ]}>
        {@note.text}
      </p>
    </article>
    """
  end

  defp icon_class(:large), do: "h-12 w-12"
  defp icon_class(_normal), do: "h-8 w-8"
end
