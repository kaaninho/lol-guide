defmodule ElixirLolCodeWeb.LiveScreenLive do
  @moduledoc """
  Zweitbildschirm für Handy/Tablet (`/summoners/:platform/:riot_id/live/screen`):
  schlichtes, dunkles Vollbild-Layout (`Layouts.screen`, ohne Navigationsleiste), große
  Schrift, Hochformat. Zeigt im Spiel Spielzeit/Level/K/D/A, nächstes Item (+ fehlendes
  Gold), eigene Matchup-Notizen (groß), die zwei besten situativen Items mit Begründung,
  Item-Vergleich und Spickzettel-Kurzfassung; sonst „Warte auf Spielstart …“ und
  schaltet beim nächsten Poll automatisch um.

  Polling serverseitig über `ItemAdvicePoller` (mit `:live_puuid`, ohne Spectator – keine
  Riot-Anfragen; 3 s im Spiel, 5 s beim Warten) und `LiveCompanionLoader`. Der Live-Client
  läuft auf dem PC des Servers, das Handy sieht nur die LiveView. Wake-Lock per JS-Hook
  `WakeLock` (`assets/js/app.js`).

  Der Spieler muss getrackt sein (PUUID aus der lokalen Datenbank), sonst ein Hinweis.
  """
  use ElixirLolCodeWeb, :live_view

  alias ElixirLolCode.LiveCompanion

  alias ElixirLolCodeWeb.{
    DDragon,
    ItemAdviceComponents,
    ItemAdvicePoller,
    Layouts,
    LiveCompanionLoader,
    MatchupNotesComponent,
    SummonerPath
  }

  alias ElixirLolCodeWeb.LiveCompanionComponents, as: Companion

  @waiting_poll_ms 5_000

  @impl true
  def mount(%{"platform" => platform, "riot_id" => slug}, _session, socket) do
    riot_id = SummonerPath.from_slug(slug)
    player = LiveCompanion.find_player(riot_id, platform)

    socket =
      socket
      |> assign(:page_title, "Zweitbildschirm · #{riot_id}")
      |> assign(:riot_id, riot_id)
      |> assign(:platform, platform)
      |> assign(:slug, slug)
      |> assign(:version, DDragon.default_version())
      |> assign(:live_puuid, player && player.puuid)

    socket =
      if player do
        socket
        |> ItemAdvicePoller.attach(slow_ms: @waiting_poll_ms)
        |> LiveCompanionLoader.attach()
      else
        socket
      end

    {:ok, socket, layout: {Layouts, :screen}}
  end

  # `:live_snapshot_updated` reicht der LiveCompanionLoader durch – hier nichts weiter zu tun.
  @impl true
  def handle_info(:live_snapshot_updated, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div id="live-screen" phx-hook="WakeLock" class="space-y-4 text-xl">
      <div id="screen-bar" class="flex items-center justify-between text-sm text-slate-500">
        <span class="font-bold">Rift<span class="text-emerald-500">Ledger</span> · {@riot_id}</span>
        <.link navigate={~p"/summoners/#{@platform}/#{@slug}/live"} class="hover:text-slate-300">
          ← Live-Seite
        </.link>
      </div>

      <.not_tracked :if={is_nil(@live_puuid)} riot_id={@riot_id} platform={@platform} slug={@slug} />

      <%= if @live_puuid do %>
        <.in_game
          :if={in_game?(@item_advice, @live_snapshot)}
          advice={elem(@item_advice, 1)}
          snapshot={@live_snapshot}
          comparison={@item_comparison}
          cheat_sheet={@cheat_sheet}
          puuid={@live_puuid}
        />
        <.waiting :if={!in_game?(@item_advice, @live_snapshot)} state={@item_advice} />
      <% end %>
    </div>
    """
  end

  attr :riot_id, :string, required: true
  attr :platform, :string, required: true
  attr :slug, :string, required: true

  defp not_tracked(assigns) do
    ~H"""
    <div id="screen-not-tracked" class="mt-24 text-center">
      <p class="text-3xl font-bold">Spieler nicht gespeichert</p>
      <p class="mt-4 text-lg text-slate-400">
        Öffne einmal das <.link
          navigate={~p"/summoners/#{@platform}/#{@slug}"}
          class="text-emerald-400 underline"
        >
          Profil von {@riot_id}
        </.link>, dann funktioniert der Zweitbildschirm.
      </p>
    </div>
    """
  end

  attr :state, :any, required: true

  defp waiting(assigns) do
    ~H"""
    <div
      id="screen-waiting"
      class="flex min-h-[70vh] flex-col items-center justify-center gap-6 text-center"
    >
      <div class="h-14 w-14 animate-spin rounded-full border-4 border-slate-800 border-t-emerald-400" />
      <p class="text-4xl font-bold">Warte auf Spielstart …</p>
      <p class="text-lg text-slate-500">{waiting_detail(@state)}</p>
    </div>
    """
  end

  attr :advice, :map, required: true
  attr :snapshot, :map, required: true
  attr :comparison, :any, required: true
  attr :cheat_sheet, :any, required: true
  attr :puuid, :string, required: true

  defp in_game(assigns) do
    me = assigns.snapshot.me

    assigns =
      assigns
      |> assign(:me, me)
      |> assign(:matchup, MatchupNotesComponent.snapshot_matchup(assigns.snapshot, nil))
      |> assign(
        :missing,
        LiveCompanion.missing_gold(assigns.advice.target_cost, assigns.advice.gold)
      )

    ~H"""
    <div id="screen-in-game" class="space-y-4">
      <section
        id="screen-stats"
        class="grid grid-cols-3 gap-2 rounded-2xl bg-slate-900 p-4 text-center"
      >
        <div>
          <p class="text-sm text-slate-500">Spielzeit</p>
          <p class="text-3xl font-bold tabular-nums">{clock(@snapshot.game_time)}</p>
        </div>
        <div>
          <p class="text-sm text-slate-500">Level</p>
          <p class="text-3xl font-bold tabular-nums">{@me.level}</p>
        </div>
        <div>
          <p class="text-sm text-slate-500">K/D/A</p>
          <p class="text-3xl font-bold tabular-nums">{@me.kills}/{@me.deaths}/{@me.assists}</p>
        </div>
      </section>

      <.live_component
        module={MatchupNotesComponent}
        id="screen-notes"
        puuid={@puuid}
        champion={elem(@matchup, 0)}
        opponent={elem(@matchup, 1)}
        version={DDragon.default_version()}
        size={:large}
      />

      <section id="screen-next-item" class="rounded-2xl bg-slate-900 p-4">
        <p class="text-sm uppercase tracking-wider text-slate-500">Nächstes Item</p>
        <%= if @advice.next_item do %>
          <div class="mt-2 flex items-start gap-4">
            <img
              src={
                DDragon.item_icon_url(
                  @advice.version || DDragon.default_version(),
                  @advice.next_item.key
                )
              }
              alt={@advice.next_item.label}
              class="h-20 w-20 shrink-0 rounded-lg bg-slate-800"
            />
            <div class="min-w-0 space-y-1">
              <p class="flex flex-wrap items-center gap-2 text-3xl font-bold text-emerald-300">
                <span>{@advice.next_item.label}</span>
                <ItemAdviceComponents.tier_badge
                  :if={@advice.next_tier}
                  tier={@advice.next_tier}
                  size={:large}
                />
              </p>
              <p :if={@advice.complete_now?} class="text-2xl font-semibold text-emerald-400">
                Jetzt kaufbar!
              </p>
              <p :if={!@advice.complete_now? and @missing} class="text-2xl text-amber-300">
                Fehlen noch {LiveCompanion.gold(@missing)} Gold
              </p>
              <p
                :if={@advice.next_reasons != []}
                id="screen-next-reason"
                class="text-lg text-slate-300"
              >
                {hd(@advice.next_reasons)}
              </p>
            </div>
          </div>
        <% else %>
          <p class="mt-1 text-xl text-slate-400">Keine Empfehlung – zu wenige Daten.</p>
        <% end %>
      </section>

      <section
        :if={@advice.situational != []}
        id="screen-situational"
        class="rounded-2xl bg-slate-900 p-4"
      >
        <p class="text-sm uppercase tracking-wider text-slate-500">Situativ empfohlen</p>
        <ItemAdviceComponents.situational
          id="screen-situational-list"
          recommendations={@advice.situational}
          version={@advice.version || DDragon.default_version()}
          limit={2}
          size={:large}
          class="mt-2"
        />
      </section>

      <section id="screen-comparison" class="rounded-2xl bg-slate-900 p-4">
        <p class="text-sm uppercase tracking-wider text-slate-500">Lane-Gegner</p>
        <%= if @comparison do %>
          <p class={["mt-1 text-3xl font-bold", Companion.verdict_class(@comparison.verdict)]}>
            {Companion.verdict_label(@comparison.verdict)}
          </p>
          <p class="mt-1 text-lg">{@comparison.advice}</p>
          <p class="mt-1 text-base text-slate-400">{@comparison.summary}</p>
          <p class={["mt-1 text-lg", Companion.verdict_class(@comparison.level_verdict)]}>
            {@comparison.level_text}
          </p>
        <% else %>
          <p class="mt-1 text-xl text-slate-400">Kein Lane-Gegner erkennbar.</p>
        <% end %>
      </section>

      <section id="screen-cheat-sheet" class="rounded-2xl bg-slate-900 p-4">
        <p class="text-sm uppercase tracking-wider text-slate-500">Spickzettel</p>
        <%= case @cheat_sheet do %>
          <% {:ok, sheet} -> %>
            <p class="mt-1 text-2xl font-semibold">
              {sheet.champion_name} <span class="text-slate-500">vs.</span>
              <span class="text-rose-300">{sheet.opponent_name}</span>
            </p>
            <ul class="mt-2 space-y-2 text-lg">
              <li :for={line <- sheet.short}>{line}</li>
            </ul>
          <% :loading -> %>
            <p class="mt-1 text-xl text-slate-400">Lädt …</p>
          <% _other -> %>
            <p class="mt-1 text-xl text-slate-400">Kein Spickzettel (kein Lane-Gegner).</p>
        <% end %>
      </section>
    </div>
    """
  end

  defp in_game?({:ok, _advice}, %{me: %{}}), do: true
  defp in_game?(_state, _snapshot), do: false

  defp waiting_detail({:other_player, riot_id}) when is_binary(riot_id),
    do: "Am PC spielt gerade #{riot_id}."

  defp waiting_detail({:error, _reason}), do: "Kein Spiel auf dem PC erreichbar."
  defp waiting_detail(_state), do: "Die Seite schaltet automatisch um, sobald das Spiel läuft."

  defp clock(seconds) do
    seconds = trunc(seconds)

    "#{div(seconds, 60)}:#{seconds |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end
end
