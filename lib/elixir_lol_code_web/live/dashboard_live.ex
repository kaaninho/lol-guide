defmodule ElixirLolCodeWeb.DashboardLive do
  @moduledoc """
  Übersichtsseite (`/`) für den Standardspieler (`Dashboard.default_player/0`):
  Live-Game (volle Breite), „Letztes Spiel – Auswertung“ (volle Breite, `PostGame`), darunter
  Deine Form | Deine Champions im Patch | Daten & Crawler | Patch-Änderungen | Ziele (`Goals`).
  Ohne getrackten Spieler eine Leerseite mit Suchformular.

  Aktualisierung ohne Neuladen:
    * alle #{div(5_000, 1000)} s: Live Client Data API auf diesem PC (`Dashboard.live/2`, keine
      Riot-Anfrage) und das Riot-Kontingent (Rate-Limiter, lokal)
    * PubSub: Sync-Status des Spielers (`{:sync_status, _}`; nach einem Sync werden Form,
      Champions und die Auswertung des letzten Spiels neu geladen) und Meta-Crawler (`{:meta_crawl, _}`)
    * Spielende: wechselt die Live-Kachel von „im Spiel“ weg, wird nach
      `PostGame.sync_delay_ms/0` genau EIN Sync angestoßen (`PostGame.request_sync/1`, läuft wie
      jeder Sync über den Rate-Limiter), damit das Spiel und seine Auswertung ohne Warten erscheinen

  Champion-Auswahl: außerhalb eines Spiels fragt derselbe Poll die lokale League-Client-API
  (`ChampSelect.session/0`); läuft eine Auswahl, zeigt die Live-Kachel stattdessen Top-3-Picks
  und -Bans (`ChampSelectState`, `ChampSelectComponents.tile/1`).

  Teures (Spiele, Meta, Crawler-Zähler, Matchup) läuft asynchron.
  """
  use ElixirLolCodeWeb, :live_view

  alias ElixirLolCode.{Dashboard, Goals, MetaRetention, PatchDiff, PostGame}
  alias ElixirLolCode.Dashboard.Live
  alias ElixirLolCode.Profiles.Core, as: ProfilesCore

  alias ElixirLolCodeWeb.{
    ChampSelectComponents,
    ChampSelectState,
    DashboardComponents,
    GoalsComponents,
    PatchDiffComponents,
    PostGameComponents,
    SummonerPath
  }

  @poll :dashboard_poll
  @poll_ms 5_000
  @default_platform "euw1"

  @impl true
  def mount(_params, _session, socket) do
    socket = assign(socket, :page_title, "Übersicht")

    case Dashboard.default_player() do
      nil -> {:ok, mount_empty(socket)}
      player -> {:ok, mount_player(socket, player)}
    end
  end

  defp mount_empty(socket) do
    socket
    |> assign(:player, nil)
    |> assign(:platforms, ProfilesCore.platforms())
    |> assign(:error, nil)
    |> assign(:form, to_form(%{"riot_id" => "", "platform" => @default_platform}))
  end

  defp mount_player(socket, player) do
    riot_id = Dashboard.riot_id(player)
    slug = slug(riot_id)
    data = Dashboard.data_status(player)

    socket =
      socket
      |> assign(:player, player)
      |> assign(:riot_id, riot_id)
      |> assign(:profile_path, ~p"/summoners/#{player.platform}/#{slug}")
      |> assign(:now, DateTime.utc_now())
      |> assign(:live, %Live{})
      |> assign(:live_prepared, false)
      |> assign(:live_timer, nil)
      |> assign(:matchup_key, nil)
      |> assign(:matchup, nil)
      |> assign(:crawl, nil)
      |> assign(:storage, nil)
      |> assign(:sync, data.sync)
      |> assign(:budget, data.budget)
      |> assign(:key_configured?, data.key_configured?)
      |> assign(:review, nil)
      |> assign(:post_game_pending?, false)
      |> ChampSelectState.init()
      |> load_overview()
      |> load_review()

    if connected?(socket) do
      :ok = Dashboard.subscribe(player)
      :ok = MetaRetention.subscribe()
      send(self(), @poll)

      socket
      |> start_async(:crawl, fn -> Dashboard.crawl_status() end)
      |> start_async(:storage, fn -> MetaRetention.storage() end)
    else
      socket
    end
  end

  defp slug(riot_id) do
    case SummonerPath.to_slug(riot_id) do
      {:ok, slug} -> slug
      :error -> URI.encode(riot_id)
    end
  end

  defp load_overview(socket) do
    puuid = socket.assigns.player.puuid

    socket
    |> assign_async(:overview, fn -> {:ok, %{overview: Dashboard.overview(puuid)}} end)
    |> assign_async(:patch_diff, fn -> {:ok, %{patch_diff: PatchDiff.for_player(puuid)}} end)
    |> assign_async(:goals, fn -> {:ok, %{goals: Goals.active_progress(puuid)}} end)
  end

  defp load_review(socket) do
    puuid = socket.assigns.player.puuid
    start_async(socket, :review, fn -> PostGame.latest_review(puuid) end)
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  @impl true
  def handle_event("search", %{"riot_id" => riot_id, "platform" => platform} = params, socket) do
    case SummonerPath.to_slug(riot_id) do
      {:ok, slug} ->
        {:noreply, push_navigate(socket, to: ~p"/summoners/#{platform}/#{slug}")}

      :error ->
        {:noreply,
         socket
         |> assign(:form, to_form(params))
         |> assign(:error, "Bitte eine Riot-ID wie Name#TAG eingeben.")}
    end
  end

  def handle_event("crawl_pause", _params, socket) do
    :ok = Dashboard.pause_crawler()
    {:noreply, assign(socket, :crawl, Dashboard.crawl_status())}
  end

  def handle_event("crawl_resume", _params, socket) do
    :ok = Dashboard.resume_crawler()
    {:noreply, assign(socket, :crawl, Dashboard.crawl_status())}
  end

  # ---------------------------------------------------------------------------
  # Polling, PubSub, Async
  # ---------------------------------------------------------------------------

  @impl true
  def handle_info(@poll, socket) do
    %{player: player, live_prepared: prepared?} = socket.assigns

    socket =
      socket
      |> cancel_timer()
      |> assign(:now, DateTime.utc_now())
      |> assign(:budget, Dashboard.budget(player.puuid))
      |> start_async(:live, fn -> Dashboard.live(player, prepare: not prepared?) end)
      |> poll_champ_select()

    {:noreply, socket}
  end

  def handle_info({:sync_status, status}, socket) do
    was_running? = socket.assigns.sync.state in [:syncing, :backfilling]
    running? = status.state in [:syncing, :backfilling]
    socket = assign(socket, :sync, status)

    socket =
      if was_running? and not running? do
        socket
        |> assign(:player, Dashboard.reload_player(socket.assigns.player))
        |> assign(:now, DateTime.utc_now())
        |> assign(:post_game_pending?, false)
        |> load_overview()
        |> load_review()
      else
        socket
      end

    {:noreply, socket}
  end

  def handle_info({:meta_crawl, status}, socket), do: {:noreply, assign(socket, :crawl, status)}

  # Nach jeder Meta-Bereinigung (stündlich): Speicherbelegung neu.
  def handle_info({:meta_retention, storage}, socket),
    do: {:noreply, assign(socket, :storage, storage)}

  # Spielende erkannt (siehe `maybe_sync_after_game/2`): genau ein Sync.
  def handle_info(:post_game_sync, socket) do
    case PostGame.request_sync(socket.assigns.player.puuid) do
      :ok -> {:noreply, socket}
      {:error, _reason} -> {:noreply, assign(socket, :post_game_pending?, false)}
    end
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:live, result, socket) do
    live =
      case result do
        {:ok, %Live{} = live} -> live
        _exit -> %Live{state: :not_in_game}
      end

    socket =
      socket
      |> maybe_sync_after_game(live)
      |> assign(:live, live)
      |> assign(:live_prepared, socket.assigns.live_prepared or live.state == :in_game)
      |> maybe_load_matchup(live)
      |> schedule()

    {:noreply, socket}
  end

  def handle_async(name, result, socket) when name in [:champ_select, :champ_advice],
    do:
      {:noreply, ChampSelectState.handle_async(name, result, socket, socket.assigns.player.puuid)}

  def handle_async(:matchup, {:ok, {key, matchup}}, socket) do
    if key == socket.assigns.matchup_key,
      do: {:noreply, assign(socket, :matchup, matchup)},
      else: {:noreply, socket}
  end

  def handle_async(:matchup, {:exit, _reason}, socket), do: {:noreply, socket}

  def handle_async(:review, {:ok, result}, socket),
    do: {:noreply, assign(socket, :review, result)}

  def handle_async(:review, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :review, {:error, :failed})}

  def handle_async(:crawl, {:ok, status}, socket) do
    # Eine PubSub-Meldung kann schneller gewesen sein – die gewinnt.
    {:noreply, assign(socket, :crawl, socket.assigns.crawl || status)}
  end

  def handle_async(:crawl, {:exit, _reason}, socket), do: {:noreply, socket}

  def handle_async(:storage, {:ok, storage}, socket),
    do: {:noreply, assign(socket, :storage, socket.assigns.storage || storage)}

  def handle_async(:storage, {:exit, _reason}, socket), do: {:noreply, socket}

  # Übergang „im Spiel“ → etwas anderes: nach kurzer Wartezeit EINEN Sync anstoßen.
  defp maybe_sync_after_game(socket, %Live{state: state}) do
    if PostGame.auto_sync?() and PostGame.game_ended?(socket.assigns.live.state, state) do
      Process.send_after(self(), :post_game_sync, PostGame.sync_delay_ms())
      assign(socket, :post_game_pending?, true)
    else
      socket
    end
  end

  defp maybe_load_matchup(socket, %Live{state: :in_game, champion: champion, opponent: opponent})
       when is_binary(champion) and is_binary(opponent) do
    key = {champion, opponent}

    if key == socket.assigns.matchup_key do
      socket
    else
      puuid = socket.assigns.player.puuid

      socket
      |> assign(matchup_key: key, matchup: nil)
      |> start_async(:matchup, fn -> {key, Dashboard.matchup(puuid, champion, opponent)} end)
    end
  end

  defp maybe_load_matchup(socket, _live), do: assign(socket, matchup_key: nil, matchup: nil)

  # Im Spiel gibt es keine Champion-Auswahl – dann den Client nicht zusätzlich fragen.
  defp poll_champ_select(%{assigns: %{live: %Live{state: :in_game}}} = socket),
    do: ChampSelectState.init(socket)

  defp poll_champ_select(socket), do: ChampSelectState.poll(socket)

  defp schedule(socket) do
    socket = cancel_timer(socket)
    assign(socket, :live_timer, Process.send_after(self(), @poll, @poll_ms))
  end

  defp cancel_timer(%{assigns: %{live_timer: ref}} = socket) when is_reference(ref) do
    Process.cancel_timer(ref)
    assign(socket, :live_timer, nil)
  end

  defp cancel_timer(socket), do: socket

  # ---------------------------------------------------------------------------
  # Render
  # ---------------------------------------------------------------------------

  @impl true
  def render(%{player: nil} = assigns) do
    ~H"""
    <section id="dashboard-empty" class="mx-auto max-w-xl pt-10 sm:pt-20">
      <h1 class="text-center text-4xl font-bold tracking-tight text-slate-100 sm:text-5xl">
        Rift<span class="text-emerald-400">Ledger</span>
      </h1>
      <p class="mt-3 text-center text-slate-300">Willkommen! Noch ist kein Spieler gespeichert.</p>
      <p class="mt-1 text-center text-sm text-slate-400">
        Suche deine Riot-ID – danach zeigt diese Seite deine Übersicht: Live-Spiel, Form,
        Champions im Patch und den Stand der Daten.
      </p>
      <DashboardComponents.search_form form={@form} platforms={@platforms} error={@error} />
    </section>
    """
  end

  def render(assigns) do
    assigns =
      assigns
      |> assign(
        :key_state,
        Dashboard.api_key_state(assigns.key_configured?, assigns.crawl, assigns.sync)
      )
      |> assign(:champ_session, ChampSelectState.session(assigns))

    ~H"""
    <div id="dashboard" class="space-y-4">
      <div class="flex flex-wrap items-baseline justify-between gap-2">
        <h1 class="text-2xl font-bold text-slate-100">
          Hallo, <span id="dashboard-player">{@riot_id}</span>
        </h1>
        <div class="flex gap-4 text-sm">
          <.link navigate={@profile_path} class="text-emerald-400 hover:text-emerald-300">
            Profil
          </.link>
          <.link navigate={~p"/search"} class="text-slate-400 hover:text-slate-200">
            Anderen Spieler suchen
          </.link>
        </div>
      </div>

      <%= if @live.state != :in_game and @champ_session do %>
        <ChampSelectComponents.tile
          session={@champ_session}
          advice={@champ_advice}
          version={version(@overview)}
          path={@profile_path <> "/champ-select"}
        />
      <% else %>
        <DashboardComponents.live_tile
          live={@live}
          matchup={@matchup}
          version={version(@overview)}
          live_path={@profile_path <> "/live"}
        />
      <% end %>

      <PostGameComponents.review_tile
        result={@review}
        now={@now}
        games_path={@profile_path <> "/games"}
        pending?={@post_game_pending?}
      />

      <div class="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
        <.async_result :let={overview} assign={@overview}>
          <:loading>
            <.placeholder id="dashboard-form" title="Deine Form" />
            <.placeholder id="dashboard-champions" title="Deine Champions im Patch" />
          </:loading>
          <:failed>
            <.placeholder
              id="dashboard-form"
              title="Deine Form"
              text="Konnte nicht geladen werden."
            />
            <.placeholder
              id="dashboard-champions"
              title="Deine Champions im Patch"
              text="Konnte nicht geladen werden."
            />
          </:failed>
          <DashboardComponents.form_tile
            overview={overview}
            now={@now}
            profile_path={@profile_path}
            insights_path={@profile_path <> "/insights"}
          />
          <DashboardComponents.champions_tile overview={overview} />
        </.async_result>

        <DashboardComponents.data_tile
          player={@player}
          sync={@sync}
          crawl={@crawl}
          storage={@storage}
          budget={@budget}
          key_state={@key_state}
          now={@now}
          profile_path={@profile_path}
        />

        <PatchDiffComponents.patch_tile result={@patch_diff} version={version(@overview)} />

        <GoalsComponents.dashboard_tile result={@goals} goals_path={@profile_path <> "/goals"} />
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :text, :string, default: "Wird geladen …"

  defp placeholder(assigns) do
    ~H"""
    <DashboardComponents.tile id={@id} title={@title}>
      <p class="text-sm text-slate-500">{@text}</p>
    </DashboardComponents.tile>
    """
  end

  defp version(%{ok?: true, result: %{version: version}}), do: version
  defp version(_overview), do: ElixirLolCodeWeb.DDragon.default_version()
end
