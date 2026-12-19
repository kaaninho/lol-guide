defmodule ElixirLolCodeWeb.LaneLive do
  @moduledoc """
  Lane-Phase im Detail (Minute 1–15) pro eigenem Champion und optional pro Lane-Gegner.

  Beim Aufbau werden fehlende Spiele asynchron aus den gespeicherten Timelines
  abgeleitet (`LaneDetails.derive_missing/2`); der Fortschritt kommt als Nachricht.
  """
  use ElixirLolCodeWeb, :live_view

  import ElixirLolCodeWeb.InsightsComponents, only: [section_card: 1]
  import ElixirLolCodeWeb.LaneComponents

  alias ElixirLolCode.LaneDetails
  alias ElixirLolCodeWeb.{DDragon, SummonerPath}

  @impl true
  def mount(%{"platform" => platform, "riot_id" => slug}, _session, socket) do
    riot_id = SummonerPath.from_slug(slug)

    socket =
      socket
      |> assign(:page_title, "Lane-Phase · #{riot_id}")
      |> assign(:riot_id, riot_id)
      |> assign(:platform, platform)
      |> assign(:profile_path, ~p"/summoners/#{platform}/#{slug}")
      |> assign(:insights_path, ~p"/summoners/#{platform}/#{slug}/insights")
      |> assign(:map_url, map_url())
      |> assign(status: :loading, progress: nil, error: nil)
      |> assign(lane_games: [], names: %{}, champions: [], opponents: [])
      |> assign(champion: "", opponent: "", metric: "gold", analysis: nil)

    socket =
      if connected?(socket) do
        lv = self()
        start_async(socket, :load, fn -> load(riot_id, platform, lv) end)
      else
        socket
      end

    {:ok, socket}
  end

  defp load(riot_id, platform, lv) do
    progress = fn done, total -> send(lv, {:lane_progress, done, total}) end

    with {:ok, player} <- LaneDetails.resolve_player(riot_id, platform),
         {:ok, _counts} <- LaneDetails.derive_missing(player.puuid, on_progress: progress) do
      {:ok,
       %{lane_games: LaneDetails.lane_games(player.puuid), names: LaneDetails.champion_names()}}
    end
  end

  defp map_url,
    do: "https://ddragon.leagueoflegends.com/cdn/#{DDragon.default_version()}/img/map/map11.png"

  @impl true
  def handle_async(:load, {:ok, {:ok, %{lane_games: games, names: names}}}, socket) do
    champions = LaneDetails.champions(games, names)

    champion =
      case champions do
        [%{key: key} | _] -> key
        [] -> ""
      end

    {:noreply,
     socket
     |> assign(status: :ready, lane_games: games, names: names, champions: champions)
     |> select(champion, "")}
  end

  def handle_async(:load, {:ok, {:error, reason}}, socket),
    do: {:noreply, assign(socket, status: :error, error: reason)}

  def handle_async(:load, {:exit, reason}, socket),
    do: {:noreply, assign(socket, status: :error, error: {:exit, reason})}

  @impl true
  def handle_info({:lane_progress, done, total}, socket),
    do: {:noreply, assign(socket, :progress, %{done: done, total: total})}

  @impl true
  def handle_event("select", params, socket) do
    champion = Map.get(params, "champion", "")
    # Neuer Champion → Gegner-Auswahl zurücksetzen.
    opponent =
      if champion == socket.assigns.champion, do: Map.get(params, "opponent", ""), else: ""

    {:noreply, select(socket, champion, opponent)}
  end

  def handle_event("metric", %{"metric" => metric}, socket) do
    metric = if metric in Enum.map(metrics(), &elem(&1, 0)), do: metric, else: "gold"
    {:noreply, assign(socket, :metric, metric)}
  end

  defp select(socket, champion, opponent) do
    %{lane_games: games, names: names} = socket.assigns

    analysis =
      LaneDetails.analyze(games, champion: champion, opponent: opponent, champion_names: names)

    assign(socket,
      champion: champion,
      opponent: opponent,
      opponents: LaneDetails.opponents(games, blank_to_nil(champion), names),
      analysis: analysis
    )
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  @impl true
  def render(assigns) do
    ~H"""
    <div id="lane-page" class="space-y-6">
      <header class="flex flex-wrap items-end justify-between gap-3">
        <div class="min-w-0">
          <p class="text-sm text-slate-400">Lane-Phase (Minute 1–15)</p>
          <h1 class="truncate text-2xl font-bold text-slate-100 sm:text-3xl">
            {@riot_id}
            <span class="ml-1 rounded bg-slate-800 px-2 py-0.5 align-middle text-sm font-normal uppercase text-slate-400">
              {@platform}
            </span>
          </h1>
        </div>
        <div class="flex gap-2">
          <.link
            navigate={@insights_path}
            class="rounded-lg bg-slate-800 px-4 py-2 text-sm text-slate-100 hover:bg-slate-700"
          >
            Erkenntnisse
          </.link>
          <.link
            navigate={@profile_path}
            class="rounded-lg bg-slate-800 px-4 py-2 text-sm text-slate-100 hover:bg-slate-700"
          >
            Zum Profil
          </.link>
        </div>
      </header>

      <div
        :if={@status == :loading}
        id="lane-loading"
        class="flex flex-col items-center gap-4 py-24 text-slate-400"
      >
        <div class="h-10 w-10 animate-spin rounded-full border-4 border-slate-700 border-t-emerald-400" />
        <p>Lane-Phase wird aus den gespeicherten Timelines abgeleitet…</p>
        <div :if={@progress} id="lane-progress" class="w-64 text-center text-sm">
          <div class="h-2 overflow-hidden rounded-full bg-slate-800">
            <div
              class="h-full bg-emerald-400 transition-all"
              style={"width: #{percent(@progress)}%"}
            />
          </div>
          <p class="mt-2">{@progress.done} von {@progress.total} Spielen ausgewertet</p>
        </div>
      </div>

      <div
        :if={@status == :error}
        id="lane-error"
        class="mx-auto mt-16 max-w-lg rounded-2xl border border-rose-900/60 bg-rose-950/40 p-8 text-center"
      >
        <h2 class="text-xl font-semibold text-rose-200">{error_title(@error)}</h2>
        <.link
          navigate={~p"/search"}
          class="mt-6 inline-block rounded-lg bg-slate-800 px-4 py-2 text-slate-100 hover:bg-slate-700"
        >
          Zur Suche
        </.link>
      </div>

      <div
        :if={@status == :ready and @lane_games == []}
        id="lane-empty"
        class="rounded-2xl border border-slate-800 bg-slate-900/70 p-8 text-center"
      >
        <h2 class="text-lg font-semibold text-slate-100">Noch keine Lane-Daten</h2>
        <p class="mt-2 text-slate-400">
          Ausgewertet werden gespeicherte Solo/Duo-Spiele mit Timeline und Lane-Gegner (ohne Remakes).
          Lade deine Historie zuerst auf der Profilseite.
        </p>
        <.link
          navigate={@profile_path}
          class="mt-6 inline-block rounded-lg bg-emerald-500 px-4 py-2 font-semibold text-slate-950 hover:bg-emerald-400"
        >
          Zur Profilseite
        </.link>
      </div>

      <div :if={@status == :ready and @lane_games != []} id="lane" class="space-y-6">
        <form id="lane-form" phx-change="select" class="flex flex-col gap-3 sm:flex-row">
          <label class="flex-1 text-sm text-slate-400">
            Eigener Champion
            <select
              name="champion"
              class="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
            >
              <option value="">Alle Champions</option>
              {Phoenix.HTML.Form.options_for_select(option_pairs(@champions), @champion)}
            </select>
          </label>
          <label class="flex-1 text-sm text-slate-400">
            Lane-Gegner (optional)
            <select
              name="opponent"
              class="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
            >
              <option value="">Alle Gegner</option>
              {Phoenix.HTML.Form.options_for_select(option_pairs(@opponents), @opponent)}
            </select>
          </label>
        </form>

        <div id="lane-summary" class="grid grid-cols-2 gap-3 sm:grid-cols-5">
          <.stat label="Spiele" value={@analysis.games} />
          <.stat label="Siege" value={@analysis.wins} />
          <.stat label="Tode vor 15:00 (Ø)" value={number(@analysis.avg_deaths)} />
          <.stat label="Kills vor 15:00" value={@analysis.kills_total} />
          <.stat
            label="Ganks (≥ 2 Gegner)"
            value={if @analysis.gank_share, do: "#{number(@analysis.gank_share)} %", else: "–"}
          />
        </div>

        <.section_card id="lane-tips" title="Tipps">
          <:subtitle>
            Regelbasiert; erst ab 5 Spielen (bzw. 4 Toden) in der Auswahl.
          </:subtitle>
          <ul :if={@analysis.tips != []} class="space-y-2">
            <li
              :for={tip <- @analysis.tips}
              id={"lane-tip-#{tip.kind}"}
              class="rounded-lg border border-slate-800 bg-slate-950/60 px-3 py-2 text-sm text-slate-200"
            >
              {tip.text}
            </li>
          </ul>
          <p :if={@analysis.tips == []} id="lane-no-tips" class="text-sm text-slate-500">
            Noch keine Tipps – dafür braucht es mehr Spiele oder auffälligere Muster in dieser Auswahl.
          </p>
        </.section_card>

        <.section_card id="lane-curves" title="Ø-Differenz zum Lane-Gegner">
          <:subtitle>
            Pro Minute, du minus Gegner. Blasse Punkte: weniger als 5 Spiele mit Daten.
          </:subtitle>
          <div class="mb-3 flex gap-2" role="group" aria-label="Kennzahl">
            <button
              :for={{value, label} <- metrics()}
              type="button"
              id={"lane-metric-#{value}"}
              phx-click="metric"
              phx-value-metric={value}
              aria-pressed={to_string(@metric == value)}
              class={[
                "rounded-lg px-3 py-1 text-sm",
                if(@metric == value,
                  do: "bg-emerald-500 font-semibold text-slate-950",
                  else: "bg-slate-800 text-slate-300 hover:bg-slate-700"
                )
              ]}
            >
              {label}
            </button>
          </div>
          <.diff_chart
            points={Map.fetch!(@analysis.curves, String.to_existing_atom(@metric))}
            metric={@metric}
          />
        </.section_card>

        <div class="grid gap-6 lg:grid-cols-2">
          <.section_card id="lane-deaths" title="Tode nach Minute">
            <:subtitle>
              {@analysis.deaths_total} Tode vor 15:00 in {@analysis.games} Spielen.
            </:subtitle>
            <.deaths_by_minute buckets={@analysis.deaths_by_minute} />
          </.section_card>

          <.section_card id="lane-map-card" title="Wo du stirbst">
            <:subtitle>Rot: Gank (≥ 2 Gegner beteiligt), Gelb: 1 gegen 1 bzw. Turm.</:subtitle>
            <.death_map deaths={@analysis.deaths} map_url={@map_url} names={@names} />
          </.section_card>
        </div>
      </div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp stat(assigns) do
    ~H"""
    <div class="rounded-xl border border-slate-800 bg-slate-900/70 p-3">
      <p class="text-xs text-slate-500">{@label}</p>
      <p class="mt-1 text-lg font-semibold text-slate-100">{@value}</p>
    </div>
    """
  end

  defp option_pairs(options), do: Enum.map(options, &{"#{&1.label} (#{&1.games})", &1.key})

  defp percent(%{total: 0}), do: 0
  defp percent(%{done: done, total: total}), do: round(done * 100 / total)

  defp error_title(:not_found), do: "Beschwörer nicht gefunden"
  defp error_title(:rate_limited), do: "Zu viele Anfragen – bitte kurz warten"
  defp error_title(:invalid_riot_id), do: "Ungültige Riot-ID"
  defp error_title(:invalid_platform), do: "Unbekannte Plattform"
  defp error_title(_), do: "Etwas ist schiefgelaufen"
end
