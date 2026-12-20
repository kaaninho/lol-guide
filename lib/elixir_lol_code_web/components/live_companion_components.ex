defmodule ElixirLolCodeWeb.LiveCompanionComponents do
  @moduledoc """
  Karten des Live-Begleiters auf der Live-Seite: Item-Vergleich mit dem Lane-Gegner,
  Matchup-Spickzettel und der Link zum Zweitbildschirm. Zustände kommen vom
  `ElixirLolCodeWeb.LiveCompanionLoader`.
  """
  use Phoenix.Component

  alias ElixirLolCode.LiveCompanion
  alias ElixirLolCode.LiveCompanion.CheatSheet
  alias ElixirLolCodeWeb.DDragon

  # -- Item-Vergleich ----------------------------------------------------------

  attr :comparison, :any, required: true, doc: "`ItemComparison` oder `nil`"
  attr :live?, :boolean, required: true, doc: "liegt ein Live-Client-Snapshot vor?"
  attr :version, :string, required: true

  def item_comparison(assigns) do
    ~H"""
    <section id="item-comparison" class="rounded-2xl border border-slate-800 bg-slate-900/70 p-5">
      <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
        Item-Vergleich mit dem Lane-Gegner
      </h2>
      <p class="mt-1 text-xs text-slate-500">
        Nur, was im Spiel per Tab sichtbar ist: fertige Items, Item-Wert (Summe der Preise als
        Annäherung an den Goldstand) und Level.
      </p>

      <p :if={!@live?} id="item-comparison-waiting" class="mt-4 text-sm text-slate-400">
        Live-Daten erst sichtbar, wenn das Spiel auf diesem PC läuft.
      </p>
      <p
        :if={@live? and is_nil(@comparison)}
        id="item-comparison-no-opponent"
        class="mt-4 text-sm text-slate-400"
      >
        Kein Lane-Gegner erkennbar (der Client liefert keine Rolle).
      </p>

      <div :if={@comparison} class="mt-4 space-y-3">
        <p
          id="item-comparison-verdict"
          class={["text-lg font-semibold", verdict_class(@comparison.verdict)]}
        >
          {verdict_label(@comparison.verdict)} → {@comparison.advice}
        </p>
        <p id="item-comparison-summary" class="text-sm text-slate-200">{@comparison.summary}</p>
        <p
          id="item-comparison-level"
          class={["text-sm", verdict_class(@comparison.level_verdict)]}
        >
          {@comparison.level_text}
        </p>

        <div class="grid gap-3 sm:grid-cols-2">
          <.side label="Du" side={@comparison.me} version={@version} />
          <.side label="Gegner" side={@comparison.opponent} version={@version} />
        </div>

        <p :if={@comparison.opponent_basis == :fallback} class="text-xs text-slate-500">
          Lane-Gegner per Heuristik (der Client liefert keine Rolle).
        </p>
      </div>
    </section>
    """
  end

  attr :label, :string, required: true
  attr :side, :map, required: true
  attr :version, :string, required: true

  defp side(assigns) do
    ~H"""
    <div class="rounded-xl bg-slate-950/40 px-3 py-2">
      <p class="text-xs text-slate-500">
        {@label}: <span class="text-slate-200">{@side.champion_name}</span>
        · Level {@side.level} · {LiveCompanion.gold(@side.item_value)} g
      </p>
      <div class="mt-2 flex min-h-8 flex-wrap gap-1">
        <img
          :for={id <- @side.finished_items}
          src={DDragon.item_icon_url(@version, id)}
          alt={"Item #{id}"}
          class="h-8 w-8 rounded bg-slate-800"
        />
        <span :if={@side.finished_items == []} class="text-xs text-slate-600">
          noch kein fertiges Item
        </span>
      </div>
    </div>
    """
  end

  # -- Spickzettel ---------------------------------------------------------------

  attr :state, :any, required: true, doc: "`:cheat_sheet` vom `LiveCompanionLoader`"
  attr :version, :string, required: true

  def cheat_sheet(assigns) do
    ~H"""
    <section id="cheat-sheet" class="rounded-2xl border border-sky-900/50 bg-slate-900/70 p-5">
      <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
        Matchup-Spickzettel
      </h2>
      <.cheat_sheet_body state={@state} version={@version} />
    </section>
    """
  end

  attr :state, :any, required: true
  attr :version, :string, required: true

  defp cheat_sheet_body(%{state: {:ok, %CheatSheet{}}} = assigns) do
    assigns = assign(assigns, :sheet, elem(assigns.state, 1))

    ~H"""
    <p class="mt-1 text-lg font-semibold text-slate-100">
      {@sheet.champion_name} <span class="text-slate-500">vs.</span>
      <span class="text-rose-300">{@sheet.opponent_name}</span>
    </p>

    <div class="mt-4 grid gap-4 md:grid-cols-3">
      <div id="cheat-sheet-meta">
        <h3 class="text-xs uppercase text-slate-500">Meta Silber/Gold</h3>
        <p :if={@sheet.meta} class="mt-1 text-sm text-slate-200">
          Winrate {percent(@sheet.meta.win_rate)} · {LiveCompanion.gold(@sheet.meta.games)} Spiele
        </p>
        <p class={["mt-1 text-sm", phase_class(@sheet.phase)]}>{@sheet.phase_text}</p>
        <p :if={@sheet.meta} class="mt-1 text-xs text-slate-500">
          {source_label(@sheet.meta.source)}
        </p>
      </div>

      <div id="cheat-sheet-own">
        <h3 class="text-xs uppercase text-slate-500">Deine Bilanz gegen ihn</h3>
        <.own own={@sheet.own} />
      </div>

      <div id="cheat-sheet-build">
        <h3 class="text-xs uppercase text-slate-500">Was gegen ihn läuft</h3>
        <.build build={@sheet.build} version={@version} />
      </div>
    </div>
    """
  end

  defp cheat_sheet_body(%{state: :loading} = assigns) do
    ~H"""
    <p id="cheat-sheet-loading" class="mt-3 text-sm text-slate-400">Spickzettel wird geladen…</p>
    """
  end

  defp cheat_sheet_body(%{state: :no_opponent} = assigns) do
    ~H"""
    <p id="cheat-sheet-no-opponent" class="mt-3 text-sm text-slate-400">
      Kein Lane-Gegner erkennbar – ohne Gegner kein Spickzettel.
    </p>
    """
  end

  defp cheat_sheet_body(%{state: {:error, _}} = assigns) do
    ~H"""
    <p id="cheat-sheet-error" class="mt-3 text-sm text-rose-300">
      Der Spickzettel konnte nicht geladen werden.
    </p>
    """
  end

  defp cheat_sheet_body(assigns) do
    ~H"""
    <p id="cheat-sheet-waiting" class="mt-3 text-sm text-slate-400">
      Erscheint, sobald das Spiel auf diesem PC läuft.
    </p>
    """
  end

  attr :own, :map, default: nil

  defp own(%{own: nil} = assigns) do
    ~H|<p class="mt-1 text-sm text-slate-500">Spieler nicht gespeichert – keine eigenen Daten.</p>|
  end

  defp own(%{own: %{games: 0}} = assigns) do
    ~H|<p class="mt-1 text-sm text-slate-500">Noch keine eigenen Spiele in diesem Duell.</p>|
  end

  defp own(assigns) do
    ~H"""
    <p class="mt-1 text-sm text-slate-200">
      {@own.wins}S {@own.losses}N · {percent(@own.win_rate)}
    </p>
    <p :if={is_number(@own.gold_10) or is_number(@own.gold_15)} class="mt-1 text-xs text-slate-400">
      Ø Gold @10 {signed(@own.gold_10)} · @15 {signed(@own.gold_15)}
      <span :if={is_number(@own.cs_15)}>· CS @15 {signed(@own.cs_15)}</span>
      ({@own.lane_games} Spiele mit Timeline)
    </p>
    <p :if={!@own.enough?} class="mt-1 text-xs text-amber-300">
      Zu wenige eigene Spiele für eine Aussage.
    </p>
    """
  end

  attr :build, :map, required: true
  attr :version, :string, required: true

  defp build(%{build: %{core: nil, keystone: nil}} = assigns) do
    ~H|<p class="mt-1 text-sm text-slate-500">Zu wenige Meta-Daten zu Builds.</p>|
  end

  defp build(assigns) do
    ~H"""
    <div :if={@build.keystone} class="mt-1 text-sm text-slate-200">
      {@build.keystone.name}
      <span class="text-xs text-slate-500">
        {percent(@build.keystone.win_rate)} · {@build.keystone.games} Spiele · {origin(
          @build.keystone_origin
        )}
      </span>
    </div>
    <div :if={@build.core} class="mt-2">
      <div class="flex gap-1">
        <img
          :for={{id, item_name} <- Enum.zip(@build.core.key, @build.core.names)}
          src={DDragon.item_icon_url(@version, id)}
          alt={item_name}
          title={item_name}
          class="h-8 w-8 rounded bg-slate-800"
        />
      </div>
      <p class="mt-1 text-xs text-slate-400">{Enum.join(@build.core.names, " → ")}</p>
      <p class="text-xs text-slate-500">
        {percent(@build.core.win_rate)} · {@build.core.games} Spiele · {origin(@build.core_origin)}
      </p>
    </div>
    """
  end

  # -- Zweitbildschirm-Link -------------------------------------------------------

  attr :path, :string, required: true
  attr :url, :string, required: true

  def screen_link(assigns) do
    ~H"""
    <section
      id="screen-link"
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-slate-800 bg-slate-900/70 px-5 py-3 text-sm"
    >
      <a
        href={@path}
        target="_blank"
        class="rounded-lg bg-sky-500 px-3 py-1.5 font-semibold text-slate-950 hover:bg-sky-400"
      >
        Zweitbildschirm öffnen
      </a>
      <span class="text-slate-400">
        Für Handy/Tablet: <code id="screen-url" class="text-slate-200">{@url}</code>
      </span>
      <span class="text-xs text-slate-500">
        (vom Handy „localhost“ durch die IP dieses PCs ersetzen; siehe docs/STAND.md)
      </span>
    </section>
    """
  end

  # -- Helfer ---------------------------------------------------------------------

  @doc false
  def verdict_label(:ahead), do: "Item-Vorteil"
  def verdict_label(:behind), do: "Item-Nachteil"
  def verdict_label(_), do: "Ausgeglichen"

  @doc false
  def verdict_class(:ahead), do: "text-emerald-300"
  def verdict_class(:behind), do: "text-rose-300"
  def verdict_class(_), do: "text-slate-200"

  defp phase_class(:early), do: "text-amber-300"
  defp phase_class(:late), do: "text-sky-300"
  defp phase_class(:strong), do: "text-emerald-300"
  defp phase_class(:hard), do: "text-rose-300"
  defp phase_class(_), do: "text-slate-400"

  defp origin(:vs_opponent), do: "gegen ihn"
  defp origin(:general), do: "allgemein (gegen ihn zu wenige Spiele)"
  defp origin(_), do: ""

  defp source_label(%{patches: patches, games: games}),
    do: "Patch #{Enum.join(patches, " + ")} · #{LiveCompanion.gold(games)} Spiele"

  defp source_label(_), do: ""

  @doc false
  def percent(nil), do: "–"

  def percent(rate) when is_number(rate) do
    (rate * 1.0)
    |> Float.round(1)
    |> :erlang.float_to_binary(decimals: 1)
    |> String.replace(".", ",")
    |> Kernel.<>(" %")
  end

  defp signed(nil), do: "–"
  defp signed(n) when n > 0, do: "+#{LiveCompanion.gold(round(n))}"
  defp signed(n), do: LiveCompanion.gold(round(n))
end
