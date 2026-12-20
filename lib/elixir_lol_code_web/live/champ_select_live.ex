defmodule ElixirLolCodeWeb.ChampSelectLive do
  @moduledoc """
  Champion-Auswahl (`/summoners/:platform/:riot_id/champ-select`): Pick- und Ban-Vorschläge
  für den Spieler während der Champion-Auswahl im League-Client auf DIESEM PC.

  Fragt alle #{div(3_000, 1000)} s die lokale League-Client-API (`ChampSelect.session/0`,
  keine Riot-Anfrage); Vorschläge (`ChampSelect.suggestions/2`) nur bei Änderungen an
  Rolle, Picks oder Bans. Nur lesend – RiftLedger pickt oder bannt nie selbst.

  Eigene Notizen (`MatchupNotesComponent`) zum gewählten/gehoverten Champion und – sobald
  bekannt – zum Lane-Gegner. Pick-Vorschläge gegen den Lane-Gegner klappen per Klick die
  Matchup-Karte des Pick-Helfers auf (`PickCardComponent`); darunter „Starke Konter (nicht
  in deinem Pool)“ gegen den Lane-Gegner, ebenfalls mit Matchup-Karte. Solange der Lane-Gegner
  unbekannt ist, zeigt der Abschnitt „Blind-Pick“ die Gegner-Vorhersage, die Bewertung des
  eigenen Hovers und die sichersten Blind-Picks (`BlindPickComponents`).
  """
  use ElixirLolCodeWeb, :live_view

  alias ElixirLolCode.ChampSelect

  alias ElixirLolCodeWeb.{
    BlindPickComponents,
    ChampSelectComponents,
    ChampSelectState,
    DDragon,
    MatchupNotesComponent,
    SummonerPath
  }

  @poll :champ_select_poll
  @poll_ms 3_000

  @impl true
  def mount(%{"platform" => platform, "riot_id" => slug}, _session, socket) do
    riot_id = SummonerPath.from_slug(slug)

    socket =
      socket
      |> assign(:page_title, "Champion-Auswahl")
      |> assign(:riot_id, riot_id)
      |> assign(:live_path, ~p"/summoners/#{platform}/#{slug}/live")
      |> assign(:notes_path, ~p"/summoners/#{platform}/#{slug}/notes")
      |> assign(:games_path, ~p"/summoners/#{platform}/#{slug}" <> "/games")
      |> assign(:version, DDragon.default_version())
      |> ChampSelectState.init()

    case ChampSelect.find_player(riot_id, platform) do
      {:ok, player} ->
        if connected?(socket), do: send(self(), @poll)
        {:ok, assign(socket, player: player, error: nil)}

      {:error, reason} ->
        {:ok, assign(socket, player: nil, error: reason)}
    end
  end

  @impl true
  def handle_info(@poll, socket) do
    Process.send_after(self(), @poll, @poll_ms)
    {:noreply, ChampSelectState.poll(socket)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_async(name, result, socket) when name in [:champ_select, :champ_advice],
    do:
      {:noreply, ChampSelectState.handle_async(name, result, socket, socket.assigns.player.puuid)}

  @impl true
  def render(%{player: nil} = assigns) do
    ~H"""
    <div
      id="champ-select-error"
      class="mx-auto mt-10 max-w-lg rounded-2xl border border-slate-800 bg-slate-900/70 p-6 text-center"
    >
      <h1 class="text-lg font-semibold text-slate-100">Spieler nicht gespeichert</h1>
      <p class="mt-2 text-sm text-slate-400">
        {@riot_id} ist nicht getrackt – suche ihn zuerst, damit seine Spiele geladen werden.
      </p>
    </div>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, :session, ChampSelectState.session(assigns))

    ~H"""
    <div id="champ-select" class="space-y-4">
      <div class="flex flex-wrap items-baseline justify-between gap-2">
        <h1 class="text-2xl font-bold text-slate-100">Champion-Auswahl</h1>
        <.link navigate={@live_path} class="text-sm text-emerald-400 hover:text-emerald-300">
          Live-Spiel →
        </.link>
      </div>

      <%= if @session do %>
        <section class="rounded-2xl border border-sky-500/60 bg-slate-900/70 p-4 sm:p-5">
          <ChampSelectComponents.head session={@session} advice={@champ_advice} />
          <div class="mt-4">
            <ChampSelectComponents.board
              session={@session}
              names={(@champ_advice && @champ_advice.names) || %{}}
              version={@version}
            />
          </div>
        </section>

        <.live_component
          module={MatchupNotesComponent}
          id="champ-select-notes"
          puuid={@player.puuid}
          champion={@session.my_champion}
          opponent={@champ_advice && @champ_advice.opponent}
          version={@version}
          notes_path={@notes_path}
        />

        <p :if={!@champ_advice} id="champ-select-loading" class="text-sm text-slate-400">
          Vorschläge werden berechnet …
        </p>

        <section
          :if={@champ_advice && @champ_advice.blind}
          id="champ-select-blind"
          class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4"
        >
          <h2 class="mb-3 text-sm font-semibold uppercase tracking-wider text-slate-400">
            Blind-Pick – Lane-Gegner noch unbekannt
          </h2>
          <BlindPickComponents.panel
            result={@champ_advice.blind}
            names={@champ_advice.names}
            version={@version}
          />
        </section>

        <div :if={@champ_advice} class="grid gap-4 lg:grid-cols-2">
          <section
            id="champ-select-picks"
            class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4"
          >
            <h2 class="mb-3 text-sm font-semibold uppercase tracking-wider text-slate-400">
              {ChampSelectComponents.picks_title(@champ_advice)}
            </h2>
            <ChampSelectComponents.suggestions
              suggestions={@champ_advice.picks}
              names={@champ_advice.names}
              version={@version}
              empty="Keine eigenen Spiele in dieser Rolle – noch kein Pool."
              card={
                %{
                  puuid: @player.puuid,
                  role: @champ_advice.role,
                  notes_path: @notes_path,
                  games_path: @games_path
                }
              }
            />
            <p :if={@champ_advice.opponent} class="mt-2 text-[11px] text-slate-500">
              Klick auf einen Vorschlag: Matchup-Karte mit Notiz, Kern-Build, Lane-Werten und letzten Spielen.
            </p>

            <div :if={@champ_advice.opponent} id="champ-select-counters" class="mt-4">
              <h3 class="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
                Starke Konter (nicht in deinem Pool)
              </h3>
              <ChampSelectComponents.counters
                counters={@champ_advice.counters}
                names={@champ_advice.names}
                version={@version}
                card={
                  %{
                    puuid: @player.puuid,
                    role: @champ_advice.role,
                    notes_path: @notes_path,
                    games_path: @games_path
                  }
                }
              />
            </div>
          </section>
          <section
            id="champ-select-bans"
            class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4"
          >
            <h2 class="mb-3 text-sm font-semibold uppercase tracking-wider text-slate-400">
              Bannen
            </h2>
            <ChampSelectComponents.suggestions
              suggestions={@champ_advice.bans}
              names={@champ_advice.names}
              version={@version}
              empty="Kein Bann lohnt sich klar: kein häufiger Gegner, gegen den du (bzw. dein Pool laut Meta) unter 50 % liegst."
            />
          </section>
        </div>

        <p class="text-xs text-slate-500">
          Winrate = eigene Spiele gemischt mit Meta Silber/Gold (20 Meta-„Spiele“ Gewicht).
          RiftLedger liest nur mit – picken und bannen musst du selbst.
        </p>
      <% else %>
        <section
          id="champ-select-idle"
          data-state={idle_state(@champ_select)}
          class="rounded-2xl border border-slate-800 bg-slate-900/50 p-6 text-center"
        >
          <p class="text-slate-300">{idle_text(@champ_select)}</p>
          <p class="mt-1 text-sm text-slate-500">
            Die Seite prüft alle paar Sekunden den League-Client auf diesem PC.
          </p>
        </section>
      <% end %>
    </div>
    """
  end

  defp idle_state(nil), do: "checking"
  defp idle_state({:error, :not_in_champ_select}), do: "not_in_champ_select"
  defp idle_state({:error, :client_not_running}), do: "client_not_running"
  defp idle_state(_other), do: "error"

  defp idle_text(nil), do: "Prüfe League-Client …"
  defp idle_text({:error, :not_in_champ_select}), do: "Gerade keine Champion-Auswahl."

  defp idle_text({:error, :client_not_running}),
    do: "League-Client läuft nicht (oder nicht auf diesem PC)."

  defp idle_text(_other), do: "League-Client nicht erreichbar."
end
