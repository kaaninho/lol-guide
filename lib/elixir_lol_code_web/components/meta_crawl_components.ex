defmodule ElixirLolCodeWeb.MetaCrawlComponents do
  @moduledoc """
  Status-Panel des Meta-Crawlers (`MetaCrawl.Status`): Zustand, Warteschlange, Tempo,
  gezählte Spiele je Patch und Liga, Pausieren/Fortsetzen.

  Reine Funktionskomponente: Die Buttons senden `phx-click="crawl_pause"` bzw.
  `"crawl_resume"`, die einbindende LiveView ruft dann `MetaCrawl.pause/0`/`resume/0`.
  """
  use Phoenix.Component

  alias ElixirLolCode.Dashboard
  alias ElixirLolCode.MetaCrawl.Status
  alias ElixirLolCode.MetaRetention.Storage
  alias ElixirLolCodeWeb.MetaComponents

  attr :status, Status, required: true
  attr :id, :string, default: "meta-crawl-status"
  attr :storage, Storage, default: nil, doc: "Speicherbelegung (`MetaRetention.storage/0`)"
  attr :now, DateTime, default: nil

  @doc "Panel mit dem aktuellen Crawler-Zustand."
  def crawl_status(assigns) do
    assigns =
      assigns
      |> assign(:patches, patch_rows(assigns.status.patches))
      |> assign(:total, assigns.status.patches |> Enum.map(& &1.games) |> Enum.sum())

    ~H"""
    <section
      id={@id}
      data-state={@status.state}
      class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5"
    >
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div class="flex items-center gap-3">
          <span class={["h-2.5 w-2.5 rounded-full", state_dot(@status.state)]} />
          <div>
            <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
              Meta-Crawler
            </h2>
            <p id={"#{@id}-state"} class="text-sm text-slate-200">{state_label(@status.state)}</p>
          </div>
        </div>
        <button
          :if={@status.state in [:running, :waiting, :error]}
          id={"#{@id}-pause"}
          type="button"
          phx-click="crawl_pause"
          class="rounded-lg border border-slate-700 px-3 py-1.5 text-sm text-slate-300 hover:border-amber-500 hover:text-amber-300"
        >
          Pausieren
        </button>
        <button
          :if={@status.state == :paused}
          id={"#{@id}-resume"}
          type="button"
          phx-click="crawl_resume"
          class="rounded-lg bg-emerald-600 px-3 py-1.5 text-sm font-medium text-white hover:bg-emerald-500"
        >
          Fortsetzen
        </button>
      </div>

      <p :if={@status.state == :disabled} class="mt-3 text-xs text-slate-500">
        Der Crawler ist in der Konfiguration ausgeschaltet (<code>:meta_crawl, enabled</code>)
        oder läuft noch nicht. Bereits gezählte Spiele bleiben sichtbar.
      </p>
      <p
        :if={@status.state == :error && @status.last_error}
        id={"#{@id}-error"}
        class="mt-3 rounded-lg border border-rose-900/60 bg-rose-950/40 px-3 py-2 text-sm text-rose-200"
      >
        Letzter Fehler: {@status.last_error}
      </p>

      <dl class="mt-4 grid grid-cols-2 gap-3 text-sm sm:grid-cols-3 lg:grid-cols-6">
        <.stat id={"#{@id}-pending"} label="Warteschlange" value={count(@status, :pending)} />
        <.stat id={"#{@id}-done"} label="Gezählt" value={count(@status, :done)} />
        <.stat id={"#{@id}-skipped"} label="Übersprungen" value={count(@status, :skipped)} />
        <.stat id={"#{@id}-failed"} label="Fehlgeschlagen" value={count(@status, :failed)} />
        <.stat id={"#{@id}-hour"} label="Letzte Stunde" value={@status.matches_last_hour} />
        <.stat id={"#{@id}-players"} label="Spieler" value={count(@status, :players)} />
      </dl>

      <div :if={@patches != []} class="mt-4 overflow-x-auto">
        <table id={"#{@id}-patches"} class="w-full min-w-[20rem] text-left text-sm">
          <thead class="text-xs uppercase tracking-wide text-slate-500">
            <tr class="border-b border-slate-800">
              <th class="py-1.5 pr-3 font-medium">Patch</th>
              <th class="px-2 py-1.5 text-right font-medium">Silber</th>
              <th class="px-2 py-1.5 text-right font-medium">Gold</th>
              <th class="px-2 py-1.5 text-right font-medium">Gesamt</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @patches} class="border-b border-slate-800/60 last:border-0">
              <td class="py-1.5 pr-3 text-slate-200">{row.patch}</td>
              <td class="px-2 py-1.5 text-right tabular-nums text-slate-300">{row.silver}</td>
              <td class="px-2 py-1.5 text-right tabular-nums text-slate-300">{row.gold}</td>
              <td class="px-2 py-1.5 text-right tabular-nums text-slate-100">{row.total}</td>
            </tr>
          </tbody>
        </table>
      </div>
      <p :if={@patches == []} class="mt-4 text-xs text-slate-500">
        Noch keine Spiele gezählt.
      </p>
      <p :if={@total > 0} class="mt-2 text-xs text-slate-500">
        Insgesamt {@total} Spiele aus Silber und Gold gezählt.
      </p>
      <.storage_line
        :if={@storage}
        id={"#{@id}-storage"}
        storage={@storage}
        now={@now}
        rows
      />
    </section>
    """
  end

  attr :id, :string, required: true
  attr :storage, Storage, required: true
  attr :now, DateTime, default: nil
  attr :rows, :boolean, default: false, doc: "Zeilen je Tabelle zusätzlich anzeigen"

  @doc """
  Eine Zeile zur Speicherbelegung, z. B. „Datenbank 84 MB · Meta 2 Patches · letzte
  Bereinigung vor 12 Min.“; mit `rows` darunter die Zeilen je Meta-Tabelle.
  """
  def storage_line(assigns) do
    ~H"""
    <div id={@id} class="mt-3 text-xs text-slate-500">
      <p>
        Datenbank
        <span id={"#{@id}-size"} class="text-slate-300">{format_bytes(@storage.db_bytes)}</span>
        · Meta
        <span
          id={"#{@id}-patches"}
          class="text-slate-300"
          title={Enum.join(@storage.patches, ", ")}
        >
          {patch_count(length(@storage.patches))}
        </span>
        (behalten: {@storage.keep_patches}) · letzte Bereinigung
        <span id={"#{@id}-last-run"} class="text-slate-300">{last_run(@storage, @now)}</span>
      </p>
      <p :if={@rows} id={"#{@id}-rows"} class="mt-1">
        Zeilen: {MetaComponents.int(Map.get(@storage.rows, :build_stats, 0))} Builds · {MetaComponents.int(
          Map.get(@storage.rows, :matchup_stats, 0)
        )} Matchups · {MetaComponents.int(Map.get(@storage.rows, :champion_stats, 0))} Champions · {MetaComponents.int(
          Map.get(@storage.rows, :seen_matches, 0)
        )} Spiele · {MetaComponents.int(Map.get(@storage.rows, :crawl_jobs, 0))} Warteschlange
      </p>
    </div>
    """
  end

  @doc "Bytes als kurzer Text (`\"84 MB\"`, `\"1,2 GB\"`)."
  def format_bytes(bytes) when is_integer(bytes) and bytes >= 1_073_741_824,
    do: "#{decimal(bytes / 1_073_741_824)} GB"

  def format_bytes(bytes) when is_integer(bytes) and bytes >= 1_048_576,
    do: "#{round(bytes / 1_048_576)} MB"

  def format_bytes(bytes) when is_integer(bytes) and bytes > 0,
    do: "#{max(round(bytes / 1024), 1)} KB"

  def format_bytes(_bytes), do: "–"

  defp decimal(value),
    do:
      value |> Float.round(1) |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")

  defp patch_count(1), do: "1 Patch"
  defp patch_count(n), do: "#{n} Patches"

  defp last_run(%Storage{last_run: nil}, _now), do: "noch nie"
  defp last_run(%Storage{last_run: run}, now), do: Dashboard.ago(run.at, now)

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :integer, required: true

  defp stat(assigns) do
    ~H"""
    <div id={@id} class="rounded-lg bg-slate-950/60 px-3 py-2">
      <dt class="text-xs text-slate-500">{@label}</dt>
      <dd class="text-lg font-semibold tabular-nums text-slate-100">{@value}</dd>
    </div>
    """
  end

  @doc "Anzeigetext eines Crawler-Zustands."
  def state_label(:running), do: "Läuft – lädt Spiele"
  def state_label(:waiting), do: "Wartet auf Kontingent oder neue Spiele"
  def state_label(:paused), do: "Pausiert"
  def state_label(:disabled), do: "Deaktiviert"
  def state_label(:error), do: "Fehler"
  def state_label(_), do: "Unbekannt"

  defp state_dot(:running), do: "animate-pulse bg-emerald-400"
  defp state_dot(:waiting), do: "bg-sky-400"
  defp state_dot(:paused), do: "bg-amber-400"
  defp state_dot(:error), do: "bg-rose-500"
  defp state_dot(_), do: "bg-slate-600"

  defp count(%Status{counts: counts}, key), do: Map.get(counts, key, 0)

  # Reine Darstellung: Patch-Übersicht je Zeile (neuester Patch zuerst).
  defp patch_rows(patches) do
    patches
    |> Enum.group_by(& &1.patch)
    |> Enum.map(fn {patch, rows} ->
      by_tier = Map.new(rows, &{&1.tier, &1.games})
      silver = Map.get(by_tier, "SILVER", 0)
      gold = Map.get(by_tier, "GOLD", 0)
      %{patch: patch, silver: silver, gold: gold, total: Enum.sum(Map.values(by_tier))}
    end)
    |> Enum.sort_by(&patch_sort_key/1, :desc)
  end

  defp patch_sort_key(%{patch: patch}) do
    patch
    |> String.split(".")
    |> Enum.map(fn part ->
      case Integer.parse(part) do
        {n, _} -> n
        :error -> 0
      end
    end)
  end
end
