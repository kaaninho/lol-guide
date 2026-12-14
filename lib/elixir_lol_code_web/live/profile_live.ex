defmodule ElixirLolCodeWeb.ProfileLive do
  @moduledoc "Profilseite eines Beschwörers (lädt asynchron über die Shell)."
  use ElixirLolCodeWeb, :live_view

  alias ElixirLolCode.{Profiles, Sync}
  alias ElixirLolCodeWeb.{DDragon, SummonerPath, SyncPanelComponent}

  @impl true
  def mount(%{"platform" => platform, "riot_id" => slug}, _session, socket) do
    riot_id = SummonerPath.from_slug(slug)

    {:ok,
     socket
     |> assign(:page_title, riot_id)
     |> assign(:riot_id, riot_id)
     |> assign(:platform, platform)
     |> assign(:now, DateTime.utc_now())
     |> assign(:version, DDragon.default_version())
     |> assign_async(:profile, fn ->
       case Profiles.fetch_profile(riot_id, platform) do
         {:ok, profile} ->
           # Jeder gesuchte Spieler wird gespeichert/synchronisiert (läuft im Hintergrund).
           Sync.track(profile.puuid, profile.game_name, profile.tag_line, profile.platform)
           {:ok, %{profile: profile}}

         {:error, reason} ->
           {:error, reason}
       end
     end)}
  end

  # Sync-Status (PubSub-Abo der SyncPanelComponent) an die Komponente weiterreichen.
  @impl true
  def handle_info({:sync_status, status}, socket) do
    send_update(SyncPanelComponent, id: "sync-panel", status: status)
    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.async_result :let={profile} assign={@profile}>
      <:loading>
        <div id="profile-loading" class="flex flex-col items-center gap-4 py-24 text-slate-400">
          <div class="h-10 w-10 animate-spin rounded-full border-4 border-slate-700 border-t-emerald-400" />
          <p>Loading {@riot_id} ({String.upcase(@platform)})…</p>
        </div>
      </:loading>
      <:failed :let={failure}>
        <div
          id="profile-error"
          class="mx-auto mt-16 max-w-lg rounded-2xl border border-rose-900/60 bg-rose-950/40 p-8 text-center"
        >
          <h2 class="text-xl font-semibold text-rose-200">{error_title(failure)}</h2>
          <p class="mt-2 text-slate-300">{error_message(failure, @riot_id, @platform)}</p>
          <.link
            navigate={~p"/"}
            class="mt-6 inline-block rounded-lg bg-slate-800 px-4 py-2 text-slate-100 hover:bg-slate-700"
          >
            Back to search
          </.link>
        </div>
      </:failed>

      <div id="profile" class="space-y-6">
        <.header_card profile={profile} version={image_version(profile, @version)} />

        <div class="grid gap-6 lg:grid-cols-3">
          <div class="space-y-6">
            <.ranked_section ranked={profile.ranked} />
            <.stats_card stats={profile.stats} version={image_version(profile, @version)} />
            <.live_component module={SyncPanelComponent} id="sync-panel" puuid={profile.puuid} />
          </div>
          <div class="lg:col-span-2">
            <.match_list
              matches={profile.matches}
              version={image_version(profile, @version)}
              now={@now}
            />
          </div>
        </div>
      </div>
    </.async_result>
    """
  end

  # -- Komponenten -----------------------------------------------------------

  attr :profile, :map, required: true
  attr :version, :string, required: true

  defp header_card(assigns) do
    ~H"""
    <section class="flex items-center gap-5 rounded-2xl border border-slate-800 bg-slate-900/70 p-5">
      <div class="relative shrink-0">
        <img
          :if={@profile.profile_icon_id}
          src={DDragon.profile_icon_url(@version, @profile.profile_icon_id)}
          alt="Profile icon"
          class="h-20 w-20 rounded-2xl border-2 border-slate-700"
        />
        <div :if={!@profile.profile_icon_id} class="h-20 w-20 rounded-2xl bg-slate-800" />
        <span
          :if={@profile.summoner_level}
          class="absolute -bottom-2 left-1/2 -translate-x-1/2 rounded-full border border-slate-700 bg-slate-950 px-2 text-xs font-semibold text-slate-200"
        >
          {@profile.summoner_level}
        </span>
      </div>
      <div class="min-w-0">
        <h1 class="truncate text-2xl font-bold text-slate-100 sm:text-3xl">
          {@profile.game_name}<span class="text-slate-500">#{@profile.tag_line}</span>
        </h1>
        <p class="mt-1 text-sm text-slate-400">
          <span class="rounded bg-slate-800 px-2 py-0.5 uppercase">{@profile.platform}</span>
          <span :if={@profile.summoner_level} class="ml-2">Level {@profile.summoner_level}</span>
        </p>
      </div>
      <.link
        id="insights-link"
        navigate={
          ~p"/summoners/#{@profile.platform}/#{"#{@profile.game_name}-#{@profile.tag_line}"}/insights"
        }
        class="ml-auto shrink-0 rounded-lg bg-emerald-500 px-4 py-2 text-sm font-semibold text-slate-950 hover:bg-emerald-400"
      >
        Erkenntnisse
      </.link>
    </section>
    """
  end

  attr :ranked, :list, required: true

  defp ranked_section(assigns) do
    ~H"""
    <section id="ranked" class="space-y-3">
      <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">Ranked</h2>
      <p
        :if={@ranked == []}
        class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 text-slate-400"
      >
        Unranked this season.
      </p>
      <div :for={entry <- @ranked} class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4">
        <div class="flex items-center justify-between">
          <span class="text-sm text-slate-400">{queue_label(entry.queue)}</span>
          <span
            :if={entry.hot_streak}
            class="rounded-full bg-orange-500/15 px-2 py-0.5 text-xs font-semibold text-orange-300"
          >
            Hot streak
          </span>
        </div>
        <div class="mt-3 flex items-center gap-4">
          <span class={[
            "flex h-14 w-14 shrink-0 items-center justify-center rounded-xl text-lg font-black",
            tier_class(entry.tier)
          ]}>
            {tier_abbrev(entry.tier)}
          </span>
          <div>
            <p class="text-lg font-semibold text-slate-100">
              {tier_label(entry.tier)} {entry.rank}
              <span class="text-sm font-normal text-slate-400">{entry.league_points || 0} LP</span>
            </p>
            <p class="text-sm text-slate-400">
              {entry.wins}W {entry.losses}L ·
              <span class={win_rate_class(entry.win_rate)}>{fmt(entry.win_rate)}%</span>
            </p>
          </div>
        </div>
      </div>
    </section>
    """
  end

  attr :stats, :map, required: true
  attr :version, :string, required: true

  defp stats_card(assigns) do
    ~H"""
    <section id="stats" class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4">
      <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
        Last {@stats.games} games
      </h2>
      <div class="mt-3 grid grid-cols-3 gap-2 text-center">
        <div>
          <p class="text-lg font-semibold text-slate-100">{@stats.wins}W {@stats.losses}L</p>
          <p class="text-xs text-slate-500">Record</p>
        </div>
        <div>
          <p class={["text-lg font-semibold", win_rate_class(@stats.win_rate)]}>
            {fmt(@stats.win_rate)}%
          </p>
          <p class="text-xs text-slate-500">Win rate</p>
        </div>
        <div>
          <p class="text-lg font-semibold text-slate-100">{fmt(@stats.kda)}</p>
          <p class="text-xs text-slate-500">KDA</p>
        </div>
      </div>
      <p class="mt-2 text-center text-xs text-slate-500">
        {fmt(@stats.avg_kills)} / {fmt(@stats.avg_deaths)} / {fmt(@stats.avg_assists)} avg
      </p>
      <ul :if={@stats.top_champions != []} class="mt-4 space-y-2">
        <li :for={champ <- @stats.top_champions} class="flex items-center gap-3">
          <img
            src={DDragon.champion_icon_url(@version, champ.champion_name)}
            alt={champ.champion_name}
            class="h-8 w-8 rounded-lg"
          />
          <span class="flex-1 text-sm text-slate-200">{champ.champion_name}</span>
          <span class="text-xs text-slate-400">
            {champ.games} games · {fmt(Float.round(champ.wins * 100 / champ.games, 1))}%
          </span>
        </li>
      </ul>
    </section>
    """
  end

  attr :matches, :list, required: true
  attr :version, :string, required: true
  attr :now, :any, required: true

  defp match_list(assigns) do
    ~H"""
    <section id="matches" class="space-y-2">
      <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">Recent matches</h2>
      <p
        :if={@matches == []}
        class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 text-slate-400"
      >
        No recent matches found.
      </p>
      <article
        :for={m <- @matches}
        id={"match-#{m.match_id}"}
        class={[
          "flex flex-wrap items-center gap-x-5 gap-y-3 rounded-xl border-l-4 p-3 sm:flex-nowrap",
          result_class(m)
        ]}
      >
        <div class="w-24 shrink-0 text-xs">
          <p class={["font-semibold", result_text_class(m)]}>{result_label(m)}</p>
          <p class="text-slate-300">{m.queue_name}</p>
          <p class="text-slate-500">{duration(m.duration_seconds)}</p>
          <p class="text-slate-500">{relative_time(m.ended_at, @now)}</p>
        </div>
        <div class="flex items-center gap-3">
          <img
            src={DDragon.champion_icon_url(@version, m.champion_name)}
            alt={m.champion_name}
            class="h-12 w-12 rounded-xl"
          />
          <div class="text-xs text-slate-400">
            <p class="text-sm font-medium text-slate-200">{m.champion_name}</p>
            <p>Lvl {m.champion_level}</p>
          </div>
        </div>
        <div class="w-24 text-center">
          <p class="font-semibold text-slate-100">
            {m.kills} / <span class="text-rose-400">{m.deaths}</span> / {m.assists}
          </p>
          <p class="text-xs text-slate-400">{fmt(m.kda)} KDA</p>
        </div>
        <div class="w-20 text-center text-xs text-slate-400">
          <p class="text-sm text-slate-200">{m.cs} CS</p>
          <p>{fmt(m.cs_per_minute)}/min</p>
        </div>
        <div class="flex flex-wrap gap-1 sm:ml-auto">
          <img
            :for={item <- m.items}
            src={DDragon.item_icon_url(@version, item)}
            alt={"Item #{item}"}
            class="h-7 w-7 rounded-md bg-slate-800"
          />
        </div>
      </article>
    </section>
    """
  end

  # -- Darstellungshelfer ----------------------------------------------------

  defp queue_label(:solo_duo), do: "Ranked Solo/Duo"
  defp queue_label(:flex), do: "Ranked Flex"
  defp queue_label({:other, name}), do: name

  defp tier_label(nil), do: "Unranked"
  defp tier_label(tier), do: String.capitalize(tier)

  defp tier_abbrev(nil), do: "–"
  defp tier_abbrev("GRANDMASTER"), do: "GM"
  defp tier_abbrev(tier), do: String.first(tier)

  defp tier_class("IRON"), do: "bg-stone-700/40 text-stone-300"
  defp tier_class("BRONZE"), do: "bg-amber-900/40 text-amber-600"
  defp tier_class("SILVER"), do: "bg-slate-500/30 text-slate-200"
  defp tier_class("GOLD"), do: "bg-yellow-500/20 text-yellow-300"
  defp tier_class("PLATINUM"), do: "bg-teal-500/20 text-teal-300"
  defp tier_class("EMERALD"), do: "bg-emerald-500/20 text-emerald-300"
  defp tier_class("DIAMOND"), do: "bg-sky-500/20 text-sky-300"
  defp tier_class("MASTER"), do: "bg-fuchsia-500/20 text-fuchsia-300"
  defp tier_class("GRANDMASTER"), do: "bg-rose-500/20 text-rose-300"
  defp tier_class("CHALLENGER"), do: "bg-cyan-400/20 text-cyan-200"
  defp tier_class(_), do: "bg-slate-800 text-slate-400"

  defp win_rate_class(rate) when rate >= 60, do: "text-emerald-400"
  defp win_rate_class(rate) when rate >= 50, do: "text-slate-100"
  defp win_rate_class(_), do: "text-rose-400"

  defp result_label(%{remake: true}), do: "Remake"
  defp result_label(%{win: true}), do: "Victory"
  defp result_label(_), do: "Defeat"

  defp result_class(%{remake: true}), do: "border-slate-500 bg-slate-800/50"
  defp result_class(%{win: true}), do: "border-emerald-500 bg-emerald-950/40"
  defp result_class(_), do: "border-rose-500 bg-rose-950/40"

  defp result_text_class(%{remake: true}), do: "text-slate-300"
  defp result_text_class(%{win: true}), do: "text-emerald-400"
  defp result_text_class(_), do: "text-rose-400"

  defp fmt(value) when is_float(value), do: :erlang.float_to_binary(value, decimals: 1)
  defp fmt(value), do: to_string(value)

  defp duration(nil), do: ""

  defp duration(seconds) do
    "#{div(seconds, 60)}m #{seconds |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}s"
  end

  @doc false
  def relative_time(nil, _now), do: ""

  def relative_time(%DateTime{} = then, %DateTime{} = now) do
    seconds = max(DateTime.diff(now, then, :second), 0)

    cond do
      seconds < 60 -> "just now"
      seconds < 3600 -> plural(div(seconds, 60), "minute")
      seconds < 86_400 -> plural(div(seconds, 3600), "hour")
      seconds < 30 * 86_400 -> plural(div(seconds, 86_400), "day")
      seconds < 365 * 86_400 -> plural(div(seconds, 30 * 86_400), "month")
      true -> plural(div(seconds, 365 * 86_400), "year")
    end
  end

  defp plural(1, unit), do: "1 #{unit} ago"
  defp plural(n, unit), do: "#{n} #{unit}s ago"

  defp error_title({:error, :not_found}), do: "Summoner not found"
  defp error_title({:error, :rate_limited}), do: "Too many requests"
  defp error_title({:error, :invalid_riot_id}), do: "Invalid Riot ID"
  defp error_title({:error, :invalid_platform}), do: "Unknown platform"

  defp error_title({:error, reason}) when reason in [:unauthorized, :forbidden],
    do: "API key problem"

  defp error_title(_), do: "Something went wrong"

  defp error_message({:error, :not_found}, riot_id, platform),
    do:
      "We couldn't find #{riot_id} on #{String.upcase(platform)}. Check the name, tag and region."

  defp error_message({:error, :rate_limited}, _riot_id, _platform),
    do: "The Riot API rate limit was hit. Please wait a moment and try again."

  defp error_message({:error, :invalid_riot_id}, _riot_id, _platform),
    do: "A Riot ID looks like Name#TAG (name 3–16 characters, tag 2–5)."

  defp error_message({:error, :invalid_platform}, _riot_id, platform),
    do: "\"#{platform}\" is not a supported platform."

  defp error_message({:error, reason}, _riot_id, _platform)
       when reason in [:unauthorized, :forbidden],
       do: "The Riot API key is invalid or has expired. Please update RIOT_API_KEY."

  defp error_message(_failure, _riot_id, _platform),
    do: "The Riot API could not be reached. Please try again later."

  # Data-Dragon-Version passend zum neuesten Match (neue Champions/Items haben sonst keine Bilder).
  defp image_version(profile, default),
    do: DDragon.version_from_game_version(profile.game_version, default)
end
