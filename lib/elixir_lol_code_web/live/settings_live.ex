defmodule ElixirLolCodeWeb.SettingsLive do
  @moduledoc """
  Einstellungsseite (`/settings`), in Abschnitte gegliedert: Dein Spieler, League-Client,
  Meta-Crawler, Eigener Sync, Meta-Bereinigung, Nach dem Spiel, Server-Ausgaben.

  Spricht nur mit den Shells `ElixirLolCode.Settings` und `ElixirLolCode.MetaCrawl`
  (Pause-Zustand des Crawlers). Jede Änderung wird sofort gespeichert und wirkt ohne
  Neustart. Neue Einstellungen: Feld in `Settings.AppCore`/`Settings.App`, Abschnitt hier.
  """
  use ElixirLolCodeWeb, :live_view

  alias ElixirLolCode.{MetaCrawl, Settings}
  alias ElixirLolCode.Settings.AppCore

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Einstellungen")
     |> assign(:errors, %{})
     |> assign(:saved, nil)
     |> assign(:lockfile_check, nil)
     |> load()}
  end

  defp load(socket) do
    socket
    |> assign(:app, Settings.app())
    |> assign(:defaults, Settings.app_defaults())
    |> assign(:overrides, Settings.app_overrides())
    |> assign(:players, Settings.tracked_players())
    |> assign(:crawl, crawl_status())
    |> assign(:log_categories, Settings.log_categories())
    |> assign(:log_filter_active?, Settings.log_filter_active?())
  end

  defp crawl_status do
    MetaCrawl.status()
  rescue
    _error -> nil
  end

  # -- Ereignisse -------------------------------------------------------------

  @impl true
  def handle_event("save", %{"field" => field} = params, socket) do
    value = Map.get(params, "value")

    case Settings.put_app_setting(field, value) do
      :ok -> {:noreply, saved(socket, field)}
      {:error, message} -> {:noreply, error(socket, field, message)}
    end
  end

  def handle_event("reset", %{"field" => field}, socket) do
    case Settings.reset_app_setting(field) do
      :ok -> {:noreply, saved(socket, field)}
      {:error, message} -> {:noreply, error(socket, field, message)}
    end
  end

  def handle_event("check_lockfile", params, socket) do
    result = Settings.check_lockfile(Map.get(params, "value"))
    {:noreply, assign(socket, :lockfile_check, result)}
  end

  def handle_event("crawler", %{"run" => run}, socket) do
    :ok = if run == "true", do: MetaCrawl.resume(), else: MetaCrawl.pause()
    {:noreply, socket |> assign(:crawl, crawl_status()) |> assign(:saved, "crawler")}
  end

  def handle_event("toggle_log", %{"key" => key}, socket) do
    current = Enum.find(socket.assigns.log_categories, &(Atom.to_string(&1.key) == key))
    _ = current && Settings.set_log_category(key, not current.enabled)
    {:noreply, socket |> assign(:log_categories, Settings.log_categories())}
  end

  def handle_event("all_logs", %{"on" => on}, socket) do
    :ok = Settings.set_all_log_categories(on == "true")
    {:noreply, assign(socket, :log_categories, Settings.log_categories())}
  end

  defp saved(socket, field) do
    socket
    |> load()
    |> assign(:saved, field)
    |> assign(:errors, Map.delete(socket.assigns.errors, field))
    |> assign(
      :lockfile_check,
      if(field == "lockfile_path", do: nil, else: socket.assigns.lockfile_check)
    )
  end

  defp error(socket, field, message) do
    socket
    |> assign(:saved, nil)
    |> assign(:errors, Map.put(socket.assigns.errors, field, message))
  end

  # -- Darstellung --------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <section class="mx-auto max-w-3xl space-y-6 pb-16 pt-4">
      <header>
        <h1 class="text-2xl font-bold text-slate-100">Einstellungen</h1>
        <p class="mt-1 text-sm text-slate-400">
          Änderungen werden sofort gespeichert und wirken ohne Neustart. „Standard“ ist der Wert aus der Konfiguration.
        </p>
      </header>

      <.section id="settings-player" title="Dein Spieler" icon="hero-user">
        <p class="text-sm text-slate-400">
          Wird auf der Übersicht und für die Spieler-Links der Navigationsleiste verwendet.
        </p>
        <form id="form-default_player" phx-change="save" class="mt-3 flex items-center gap-2">
          <input type="hidden" name="field" value="default_player" />
          <select name="value" id="default-player-select" class={select_class()}>
            <option value="" selected={not MapSet.member?(@overrides, :default_player)}>
              Standard ({player_label(@defaults.default_player) || "automatisch"})
            </option>
            <option
              :for={player <- @players}
              value={"#{player.platform}|#{player.game_name}##{player.tag_line}"}
              selected={
                MapSet.member?(@overrides, :default_player) and
                  same_player?(@app.default_player, player)
              }
            >
              {player.game_name}#{player.tag_line} ({String.upcase(player.platform)})
            </option>
          </select>
        </form>
        <p :if={@players == []} class="mt-2 text-xs text-slate-500">
          Noch keine Spieler getrackt – such zuerst einen Spieler.
        </p>
        <.status field="default_player" saved={@saved} errors={@errors} overrides={@overrides} />
      </.section>

      <.section id="settings-client" title="League-Client" icon="hero-computer-desktop">
        <p class="text-sm text-slate-400">
          Installationsordner von League of Legends oder direkt die Datei <code>lockfile</code>
          (für Champion-Auswahl und Live-Daten auf diesem PC). Leer lassen = Standard.
        </p>
        <form id="form-lockfile_path" phx-submit="save" class="mt-3 flex flex-wrap items-center gap-2">
          <input type="hidden" name="field" value="lockfile_path" />
          <input
            id="lockfile-path-input"
            type="text"
            name="value"
            value={if MapSet.member?(@overrides, :lockfile_path), do: @app.lockfile_path, else: ""}
            placeholder={@defaults.lockfile_path}
            class="min-w-0 flex-1 rounded-lg border border-slate-700 bg-slate-950 px-3 py-1.5 text-sm text-slate-100 placeholder-slate-500 focus:border-emerald-500 focus:ring-emerald-500"
          />
          <button type="submit" class={button_class(:primary)}>Speichern</button>
          <button
            type="button"
            id="check-lockfile"
            phx-click="check_lockfile"
            class={button_class(:secondary)}
          >
            Prüfen
          </button>
        </form>
        <p class="mt-2 text-xs text-slate-500">Aktuell: <code>{@app.lockfile_path}</code></p>
        <p
          :if={@lockfile_check}
          id="lockfile-check"
          class={["mt-2 text-sm", check_class(@lockfile_check)]}
        >
          {check_text(@lockfile_check)}
        </p>
        <.status field="lockfile_path" saved={@saved} errors={@errors} overrides={@overrides} />
      </.section>

      <.section id="settings-crawler" title="Meta-Crawler" icon="hero-globe-europe-africa">
        <div class="flex flex-wrap items-center justify-between gap-2">
          <div>
            <p class="text-sm text-slate-200">Crawler läuft</p>
            <p class="text-xs text-slate-500">
              Der Zustand bleibt über Neustarts erhalten (pausiert = startet nicht automatisch).
              Status: <span id="crawler-state">{crawl_state_text(@crawl)}</span>
            </p>
          </div>
          <.switch
            id="crawler-switch"
            on={crawler_on?(@crawl)}
            click="crawler"
            values={%{"run" => to_string(not crawler_on?(@crawl))}}
            label="Meta-Crawler"
            disabled={is_nil(@crawl) or @crawl.state == :disabled}
          />
        </div>
        <.status field="crawler" saved={@saved} errors={@errors} />

        <form id="form-tiers" phx-change="save" class="mt-5">
          <input type="hidden" name="field" value="tiers" />
          <input type="hidden" name="value[]" value="" />
          <p class="text-sm text-slate-200">Ligen</p>
          <p class="text-xs text-slate-500">
            Aus welchen Ligen Spiele gesammelt werden. Standard: {tiers_text(@defaults.tiers)}.
          </p>
          <div class="mt-2 flex flex-wrap gap-2">
            <label
              :for={tier <- AppCore.tiers()}
              class="flex cursor-pointer items-center gap-1.5 rounded-lg border border-slate-700 px-2 py-1 text-sm text-slate-200"
            >
              <input
                type="checkbox"
                name="value[]"
                value={tier}
                id={"tier-#{tier}"}
                checked={tier in @app.tiers}
                class="rounded border-slate-600 bg-slate-900 text-emerald-500"
              />
              {AppCore.tier_label(tier)}
            </label>
          </div>
        </form>
        <.status field="tiers" saved={@saved} errors={@errors} overrides={@overrides} />

        <form id="form-pool_share" phx-change="save" class="mt-5">
          <input type="hidden" name="field" value="pool_share" />
          <label for="pool-share-input" class="text-sm text-slate-200">
            Gezielte Spiele (Mid/Top, dein Pool):
            <span id="pool-share-value">{percent(@app.pool_share)} %</span>
          </label>
          <p class="text-xs text-slate-500">
            Anteil der Spieler, die gezielt nach deinen Rollen/Champions ausgewählt werden. Standard: {percent(
              @defaults.pool_share
            )} %.
          </p>
          <input
            id="pool-share-input"
            type="range"
            name="value"
            min="0"
            max="100"
            step="5"
            value={percent(@app.pool_share)}
            phx-debounce="300"
            class="mt-2 w-full accent-emerald-500"
          />
        </form>
        <.status field="pool_share" saved={@saved} errors={@errors} overrides={@overrides} />

        <form id="form-background_share" phx-change="save" class="mt-5">
          <input type="hidden" name="field" value="background_share" />
          <label for="background-share-input" class="text-sm text-slate-200">
            Riot-Kontingent für den Hintergrund:
            <span id="background-share-value">{percent(@app.background_share)} %</span>
          </label>
          <p class="text-xs text-slate-500">
            Höchstanteil der Riot-Anfragen für Crawler und Hintergrund-Syncs. Deine eigenen Seitenaufrufe
            haben immer Vorrang. Standard: {percent(@defaults.background_share)} %.
          </p>
          <input
            id="background-share-input"
            type="range"
            name="value"
            min={AppCore.background_range().first}
            max={AppCore.background_range().last}
            step="5"
            value={percent(@app.background_share)}
            phx-debounce="300"
            class="mt-2 w-full accent-emerald-500"
          />
        </form>
        <.status field="background_share" saved={@saved} errors={@errors} overrides={@overrides} />
      </.section>

      <.section id="settings-sync" title="Eigener Sync" icon="hero-arrow-path">
        <form
          id="form-auto_sync_interval_ms"
          phx-change="save"
          class="flex flex-wrap items-center gap-2"
        >
          <input type="hidden" name="field" value="auto_sync_interval_ms" />
          <label for="auto-sync-select" class="text-sm text-slate-200">
            Neue Spiele automatisch laden alle
          </label>
          <select
            id="auto-sync-select"
            name="value"
            class={select_class()}
            disabled={is_nil(@app.auto_sync_interval_ms)}
          >
            <option
              :for={minutes <- AppCore.auto_sync_minutes()}
              value={minutes}
              selected={@app.auto_sync_interval_ms == :timer.minutes(minutes)}
            >
              {minutes} Min.
            </option>
          </select>
        </form>
        <p class="mt-1 text-xs text-slate-500">
          Gilt für Spieler mit eingeschaltetem Auto-Sync. Standard: {minutes_text(
            @defaults.auto_sync_interval_ms
          )}.
        </p>
        <.status field="auto_sync_interval_ms" saved={@saved} errors={@errors} overrides={@overrides} />
      </.section>

      <.section id="settings-retention" title="Meta-Bereinigung" icon="hero-trash">
        <form id="form-keep_patches" phx-change="save" class="flex flex-wrap items-center gap-2">
          <input type="hidden" name="field" value="keep_patches" />
          <label for="keep-patches-select" class="text-sm text-slate-200">Behaltene Patches</label>
          <select id="keep-patches-select" name="value" class={select_class()}>
            <option
              :for={n <- AppCore.keep_patches_range()}
              value={n}
              selected={@app.keep_patches == n}
            >
              {n}
            </option>
          </select>
        </form>
        <p class="mt-1 text-xs text-slate-500">
          Ältere Patches werden bei der stündlichen Bereinigung aus den Meta-Tabellen gelöscht. Standard: {@defaults.keep_patches}.
        </p>
        <.status field="keep_patches" saved={@saved} errors={@errors} overrides={@overrides} />
      </.section>

      <.section id="settings-post-game" title="Nach dem Spiel" icon="hero-flag">
        <div class="flex flex-wrap items-center justify-between gap-2">
          <div>
            <p class="text-sm text-slate-200">Nach Spielende automatisch syncen</p>
            <p class="text-xs text-slate-500">
              Lädt das gerade beendete Spiel, damit die Auswertung auf der Übersicht erscheint.
            </p>
          </div>
          <.switch
            id="post-game-switch"
            on={@app.post_game_sync}
            click="save"
            values={%{"field" => "post_game_sync", "value" => to_string(not @app.post_game_sync)}}
            label="Sync nach Spielende"
          />
        </div>
        <.status field="post_game_sync" saved={@saved} errors={@errors} overrides={@overrides} />

        <form
          id="form-post_game_delay_ms"
          phx-change="save"
          class="mt-4 flex flex-wrap items-center gap-2"
        >
          <input type="hidden" name="field" value="post_game_delay_ms" />
          <label for="post-game-delay-select" class="text-sm text-slate-200">Wartezeit nach Spielende</label>
          <select
            id="post-game-delay-select"
            name="value"
            class={select_class()}
            disabled={not @app.post_game_sync}
          >
            <option
              :for={minutes <- AppCore.post_game_delay_range()}
              value={minutes}
              selected={@app.post_game_delay_ms == :timer.minutes(minutes)}
            >
              {minutes} Min.
            </option>
          </select>
        </form>
        <p class="mt-1 text-xs text-slate-500">
          Riot stellt das Spiel erst kurz nach Ende bereit. Standard: {minutes_text(
            @defaults.post_game_delay_ms
          )}.
        </p>
        <.status field="post_game_delay_ms" saved={@saved} errors={@errors} overrides={@overrides} />
      </.section>

      <.section id="settings-logs" title="Server-Ausgaben (Terminal)" icon="hero-command-line">
        <p class="text-sm text-slate-400">
          Welche Meldungen der laufende Server im Terminal ausgibt.
          <strong class="text-slate-200">Warnungen und Fehler werden immer angezeigt.</strong>
        </p>
        <p :if={not @log_filter_active?} id="log-filter-inactive" class="mt-2 text-xs text-amber-300">
          In dieser Umgebung ist der Filter nicht aktiv – die Schalter werden gespeichert, wirken aber nur im Entwicklungsserver.
        </p>
        <div class="mt-3 flex gap-2">
          <button
            type="button"
            id="logs-all-off"
            phx-click="all_logs"
            phx-value-on="false"
            class={button_class(:secondary)}
          >
            Alle aus
          </button>
          <button
            type="button"
            id="logs-all-on"
            phx-click="all_logs"
            phx-value-on="true"
            class={button_class(:secondary)}
          >
            Alle an
          </button>
        </div>
        <ul class="mt-4 divide-y divide-slate-800">
          <li
            :for={category <- @log_categories}
            id={"log-#{category.key}"}
            class="flex items-center justify-between gap-4 py-3"
          >
            <div>
              <p class="text-sm text-slate-200">{category.label}</p>
              <p class="text-xs text-slate-500">{category.description}</p>
            </div>
            <.switch
              id={"log-switch-#{category.key}"}
              on={category.enabled}
              click="toggle_log"
              values={%{"key" => Atom.to_string(category.key)}}
              label={category.label}
            />
          </li>
        </ul>
      </.section>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :icon, :string, required: true
  slot :inner_block, required: true

  defp section(assigns) do
    ~H"""
    <section id={@id} class="rounded-2xl border border-slate-800 bg-slate-900/60 p-5">
      <h2 class="mb-3 flex items-center gap-2 text-lg font-semibold text-slate-100">
        <.icon name={@icon} class="h-5 w-5 text-emerald-400" />
        {@title}
      </h2>
      {render_slot(@inner_block)}
    </section>
    """
  end

  attr :id, :string, required: true
  attr :on, :boolean, required: true
  attr :click, :string, required: true
  attr :values, :map, default: %{}
  attr :label, :string, required: true
  attr :disabled, :boolean, default: false

  defp switch(assigns) do
    assigns =
      assign(
        assigns,
        :phx_values,
        Map.new(assigns.values, fn {k, v} -> {"phx-value-#{k}", v} end)
      )

    ~H"""
    <button
      type="button"
      id={@id}
      role="switch"
      aria-checked={to_string(@on)}
      aria-label={@label}
      phx-click={@click}
      disabled={@disabled}
      {@phx_values}
      class={[
        "relative inline-flex h-6 w-11 shrink-0 items-center rounded-full transition disabled:opacity-40",
        if(@on, do: "bg-emerald-500", else: "bg-slate-700")
      ]}
    >
      <span class={[
        "inline-block h-5 w-5 rounded-full bg-white shadow transition",
        if(@on, do: "translate-x-5", else: "translate-x-0.5")
      ]} />
    </button>
    """
  end

  attr :field, :string, required: true
  attr :saved, :string, default: nil
  attr :errors, :map, required: true
  attr :overrides, :any, default: nil, doc: "MapSet geänderter Felder → Knopf „Standard“"

  defp status(assigns) do
    assigns =
      assign(
        assigns,
        :overridden?,
        assigns.overrides != nil and
          MapSet.member?(assigns.overrides, String.to_existing_atom(assigns.field))
      )

    ~H"""
    <button
      :if={@overridden?}
      type="button"
      id={"reset-#{@field}"}
      phx-click="reset"
      phx-value-field={@field}
      class="mt-2 text-xs text-slate-400 underline hover:text-emerald-300"
    >
      Auf Standard zurücksetzen
    </button>
    <p :if={@errors[@field]} id={"error-#{@field}"} class="mt-2 text-sm text-rose-400">
      {@errors[@field]}
    </p>
    <p
      :if={@saved == @field and !@errors[@field]}
      id={"saved-#{@field}"}
      class="mt-2 text-xs text-emerald-400"
    >
      Gespeichert.
    </p>
    """
  end

  # -- Hilfen -------------------------------------------------------------------

  defp select_class,
    do:
      "rounded-lg border border-slate-700 bg-slate-950 py-1.5 pl-3 pr-8 text-sm text-slate-100 focus:border-emerald-500 focus:ring-emerald-500 disabled:opacity-50"

  defp button_class(:primary),
    do:
      "rounded-lg bg-emerald-500 px-3 py-1.5 text-sm font-semibold text-slate-950 hover:bg-emerald-400"

  defp button_class(:secondary),
    do:
      "rounded-lg border border-slate-700 px-3 py-1.5 text-sm text-slate-200 hover:border-emerald-500 hover:text-emerald-300"

  defp player_label(nil), do: nil

  defp player_label(%{riot_id: riot_id, platform: platform}),
    do: "#{riot_id}#{if platform, do: " (#{String.upcase(platform)})"}"

  defp same_player?(%{riot_id: riot_id, platform: platform}, player) do
    String.downcase(riot_id) == String.downcase("#{player.game_name}##{player.tag_line}") and
      platform == player.platform
  end

  defp same_player?(_preferred, _player), do: false

  defp check_class({:ok, _port}), do: "text-emerald-400"
  defp check_class(_error), do: "text-rose-400"

  defp check_text({:ok, port}), do: "Lockfile gefunden – League-Client läuft auf Port #{port}."

  defp check_text({:error, :not_found}),
    do: "Keine Lockfile gefunden. Läuft der League-Client? Stimmt der Pfad?"

  defp check_text({:error, :invalid_lockfile}), do: "Lockfile gefunden, aber nicht lesbar."

  defp crawler_on?(%{state: state}), do: state not in [:paused, :disabled]
  defp crawler_on?(_status), do: false

  defp crawl_state_text(nil), do: "unbekannt"
  defp crawl_state_text(%{state: :running}), do: "lädt"
  defp crawl_state_text(%{state: :waiting}), do: "wartet"
  defp crawl_state_text(%{state: :paused}), do: "pausiert"
  defp crawl_state_text(%{state: :disabled}), do: "per Konfiguration aus"
  defp crawl_state_text(%{state: :error}), do: "Fehler"

  defp tiers_text(tiers), do: Enum.map_join(tiers, ", ", &AppCore.tier_label/1)

  defp percent(share), do: round(share * 100)

  defp minutes_text(nil), do: "aus"
  defp minutes_text(ms) when ms < 60_000, do: "#{div(ms, 1000)} s"
  defp minutes_text(ms), do: "#{div(ms, 60_000)} Min."
end
