defmodule ElixirLolCodeWeb.LiveGameLive do
  @moduledoc """
  Live-Spiel eines Beschwörers: Teams, Ränge, Masteries, eigene Matchup-Bilanz und eigene
  Matchup-Notizen (`MatchupNotesComponent`).
  """
  use ElixirLolCodeWeb, :live_view

  alias ElixirLolCode.{LiveGame, Matchups, Notes}
  alias ElixirLolCodeWeb.{DDragon, ItemAdviceComponents, ItemAdvicePoller, SummonerPath}
  alias ElixirLolCodeWeb.MatchupNotesComponent
  alias ElixirLolCodeWeb.{EnemyTeamComponents, EnemyTeamLoader}
  alias ElixirLolCodeWeb.{LiveCompanionComponents, LiveCompanionLoader}

  @ddragon "https://ddragon.leagueoflegends.com"

  @impl true
  def mount(%{"platform" => platform, "riot_id" => slug}, _session, socket) do
    riot_id = SummonerPath.from_slug(slug)
    screen_path = ~p"/summoners/#{platform}/#{slug}/live/screen"

    {:ok,
     socket
     |> assign(:page_title, "Live-Spiel · #{riot_id}")
     |> assign(:riot_id, riot_id)
     |> assign(:platform, platform)
     |> assign(:version, DDragon.default_version())
     |> assign(:screen_path, screen_path)
     |> assign(:notes_path, ~p"/summoners/#{platform}/#{slug}/notes")
     |> assign(:screen_url, url(~p"/summoners/#{platform}/#{slug}/live/screen"))
     |> load_game()
     |> ItemAdvicePoller.attach()
     |> LiveCompanionLoader.attach()
     |> EnemyTeamLoader.attach()}
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply, load_game(socket)}
  end

  defp load_game(socket) do
    %{riot_id: riot_id, platform: platform} = socket.assigns

    assign_async(
      socket,
      :game,
      fn ->
        with {:ok, game} <- LiveGame.fetch(riot_id, platform), do: {:ok, %{game: game}}
      end,
      reset: true
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div class="flex flex-wrap items-center gap-3">
        <h1 class="text-2xl font-bold text-slate-100">
          Live-Spiel <span class="text-slate-500">· {@riot_id}</span>
        </h1>

        <button
          id="refresh-live-game"
          type="button"
          phx-click="refresh"
          disabled={@game.loading != nil}
          class="ml-auto rounded-lg bg-emerald-500 px-4 py-2 text-sm font-semibold text-slate-950 hover:bg-emerald-400 disabled:cursor-wait disabled:opacity-60"
        >
          {if @game.loading, do: "Lädt…", else: "Aktualisieren"}
        </button>
      </div>

      <LiveCompanionComponents.screen_link path={@screen_path} url={@screen_url} />

      <.async_result :let={game} assign={@game}>
        <:loading>
          <div id="live-game-loading" class="flex flex-col items-center gap-4 py-24 text-slate-400">
            <div class="h-10 w-10 animate-spin rounded-full border-4 border-slate-700 border-t-emerald-400" />
            <p>Suche laufendes Spiel von {@riot_id} ({String.upcase(@platform)})…</p>
          </div>
        </:loading>

        <:failed :let={failure}>
          <div
            id="live-game-error"
            class={[
              "mx-auto mt-16 max-w-lg rounded-2xl border p-8 text-center",
              if(not_in_game?(failure),
                do: "border-slate-800 bg-slate-900/70",
                else: "border-rose-900/60 bg-rose-950/40"
              )
            ]}
          >
            <h2 class={[
              "text-xl font-semibold",
              if(not_in_game?(failure), do: "text-slate-100", else: "text-rose-200")
            ]}>
              {error_title(failure)}
            </h2>

            <p class="mt-2 text-slate-300">{error_message(failure, @riot_id, @platform)}</p>
          </div>
        </:failed>

        <div id="live-game" class="space-y-6">
          <section class="flex flex-wrap items-center gap-x-6 gap-y-2 rounded-2xl border border-slate-800 bg-slate-900/70 px-5 py-4 text-sm">
            <span id="live-game-queue" class="font-semibold text-slate-100">{game.queue_name}</span>
            <span class="text-slate-400">
              Spielzeit
              <span id="live-game-duration" class="font-semibold text-slate-100">
                {clock(game.duration_seconds)}
              </span>
              <span class="text-xs text-slate-500">(beim Laden)</span>
            </span>

            <span class="rounded bg-slate-800 px-2 py-0.5 uppercase text-slate-300">{@platform}</span>
          </section>

          <div class="grid gap-6 lg:grid-cols-2">
            <.team_card
              :for={team <- game.teams}
              team={team}
              with_me={game.me != nil}
              version={@version}
              platform={@platform}
            />
          </div>
          <EnemyTeamComponents.enemy_team
            :if={game.me}
            enemy_team={@enemy_team}
            game_id={game.game_id}
            version={@version}
          />
          <.live_component
            :if={game.me}
            module={MatchupNotesComponent}
            id="live-notes"
            puuid={game.me.puuid}
            champion={elem(notes_matchup(game, @live_snapshot), 0)}
            opponent={elem(notes_matchup(game, @live_snapshot), 1)}
            version={@version}
            notes_path={@notes_path}
          />
          <ItemAdviceComponents.item_advice :if={game.me} state={@item_advice} version={@version} />
          <div :if={game.me} class="grid gap-6 lg:grid-cols-2">
            <LiveCompanionComponents.item_comparison
              comparison={@item_comparison}
              live?={@live_snapshot != nil}
              version={@version}
            />
            <LiveCompanionComponents.cheat_sheet state={@cheat_sheet} version={@version} />
          </div>
          <.live_component
            :if={game.me}
            module={ElixirLolCodeWeb.MatchupCardComponent}
            id="matchup-card"
            game={game}
            version={@version}
          />
          <.live_component
            :if={game.me}
            module={ElixirLolCodeWeb.OpponentPanelComponent}
            id="opponent-panel"
            game={game}
            platform={@platform}
            version={@version}
          />
          <.matchups_card :if={game.me} game={game} version={@version} />
        </div>
      </.async_result>
    </div>
    """
  end

  # -- Komponenten -----------------------------------------------------------

  attr :team, :map, required: true
  attr :with_me, :boolean, required: true
  attr :version, :string, required: true
  attr :platform, :string, required: true

  defp team_card(assigns) do
    ~H"""
    <section
      id={"team-#{@team.team_id}"}
      class={[
        "rounded-2xl border bg-slate-900/70 p-4",
        if(@team.side == :red, do: "border-rose-900/60", else: "border-sky-900/60")
      ]}
    >
      <h2 class="mb-3 flex items-center gap-2 text-sm font-semibold uppercase tracking-wider">
        <span class={if @team.side == :red, do: "text-rose-300", else: "text-sky-300"}>
          {team_label(@team, @with_me)}
        </span>
        <span class="text-xs normal-case text-slate-500">{side_label(@team.side)}</span>
      </h2>

      <ul class="space-y-2">
        <li
          :for={p <- @team.participants}
          id={"player-#{p.puuid || p.champion_key}"}
          class={[
            "flex flex-wrap items-center gap-3 rounded-xl px-3 py-2",
            if(p.me?, do: "bg-emerald-950/40 ring-1 ring-emerald-700/60", else: "bg-slate-950/40")
          ]}
        >
          <.champion_icon
            version={@version}
            id={p.champion_id}
            name={p.champion_name}
            size="h-11 w-11"
          />
          <div class="flex flex-col gap-1">
            <.spell_icon :for={s <- p.spells} version={@version} spell={s} />
          </div>

          <div class="min-w-0 flex-1">
            <p class="truncate font-semibold text-slate-100">{p.champion_name}</p>

            <p class="truncate text-xs text-slate-400">
              <.link
                :if={p.game_name && p.tag_line}
                navigate={~p"/summoners/#{@platform}/#{"#{p.game_name}-#{p.tag_line}"}"}
                class="hover:text-slate-200"
              >
                {p.game_name}<span class="text-slate-600">#{p.tag_line}</span>
              </.link>

              <span :if={!(p.game_name && p.tag_line)}>{p.game_name ||
                if(p.bot?, do: "Bot", else: "Unbekannt")}</span>
            </p>
          </div>

          <div class="w-32 text-right text-xs">
            <.rank participant={p} />
          </div>

          <div class="flex w-24 justify-end gap-1">
            <.masteries participant={p} version={@version} />
          </div>
        </li>
      </ul>
    </section>
    """
  end

  attr :participant, :map, required: true

  defp rank(%{participant: %{rank_status: :error}} = assigns) do
    ~H|<span class="rank-unavailable text-slate-500">Rang nicht verfügbar</span>|
  end

  defp rank(%{participant: %{rank_status: :skipped}} = assigns),
    do: ~H|<span class="text-slate-600">–</span>|

  defp rank(%{participant: %{solo_rank: nil}} = assigns) do
    ~H|<span class="text-slate-400">Ungerankt</span>|
  end

  defp rank(assigns) do
    ~H"""
    <p class={["font-semibold", tier_class(@participant.solo_rank.tier)]}>
      {tier_label(@participant.solo_rank)}
    </p>

    <p class="text-slate-400">
      {fmt(@participant.solo_rank.win_rate)} % · {@participant.solo_rank.wins}S {@participant.solo_rank.losses}N
    </p>
    """
  end

  attr :participant, :map, required: true
  attr :version, :string, required: true

  defp masteries(%{participant: %{mastery_status: :error}} = assigns) do
    ~H|<span class="mastery-unavailable text-xs text-slate-500">Mastery n. v.</span>|
  end

  defp masteries(assigns) do
    ~H"""
    <div
      :for={m <- @participant.masteries}
      class="mastery"
      title={"#{m.champion_name}: Stufe #{m.level}, #{points(m.points)} Punkte"}
    >
      <.champion_icon version={@version} id={m.champion_id} name={m.champion_name} size="h-7 w-7" />
    </div>
    """
  end

  attr :game, :map, required: true
  attr :version, :string, required: true

  defp matchups_card(assigns) do
    ~H"""
    <section id="matchups" class="rounded-2xl border border-slate-800 bg-slate-900/70 p-5">
      <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">
        Deine Bilanz gegen die Gegner
      </h2>

      <p class="mt-1 text-xs text-slate-500">
        Aus deinen gespeicherten Solo/Duo-Spielen, Champion als Lane-Gegner. Gold @15 = du minus Gegner.
      </p>

      <div class="mt-4 overflow-x-auto">
        <table class="w-full text-left text-sm">
          <thead class="text-xs uppercase text-slate-500">
            <tr>
              <th class="py-2 pr-3">Gegner</th>

              <th class="py-2 pr-3">Gegen diesen Champion</th>

              <th class="py-2">Mit {@game.me.champion_name}</th>
            </tr>
          </thead>

          <tbody class="divide-y divide-slate-800">
            <tr
              :for={m <- @game.enemy_matchups}
              id={"matchup-#{m.enemy.puuid || m.enemy.champion_key}"}
              class={if m.likely_lane_opponent?, do: "bg-amber-950/30"}
            >
              <td class="py-2 pr-3">
                <div class="flex items-center gap-2">
                  <.champion_icon
                    version={@version}
                    id={m.enemy.champion_id}
                    name={m.enemy.champion_name}
                    size="h-8 w-8"
                  /> <span class="font-medium text-slate-100">{m.enemy.champion_name}</span>
                  <span
                    :if={m.likely_lane_opponent?}
                    class="lane-opponent rounded bg-amber-500/20 px-1.5 py-0.5 text-xs text-amber-300"
                    title={heuristic_help(@game.lane_heuristic)}
                  >
                    wahrscheinlicher Lane-Gegner
                  </span>
                </div>
              </td>

              <td class="py-2 pr-3"><.record record={m.vs_champion} /></td>

              <td class="py-2"><.record record={m.with_my_champion} /></td>
            </tr>
          </tbody>
        </table>
      </div>

      <p class="mt-3 text-xs text-slate-500">
        Das Spectator-API liefert keine Positionen. Lane-Gegner-Markierung: {heuristic_help(nil)}
      </p>
    </section>
    """
  end

  attr :record, :map, required: true

  defp record(%{record: %{games: 0}} = assigns) do
    ~H|<span class="text-slate-600">keine Spiele</span>|
  end

  defp record(assigns) do
    ~H"""
    <span class="text-slate-200">{@record.wins}S {@record.losses}N</span>
    <span class={["ml-1 font-semibold", win_rate_class(@record.win_rate)]}>
      {fmt(@record.win_rate)} %
    </span>

    <span
      :if={@record.avg_gold_diff_at_15}
      class={["ml-2 text-xs", gold_class(@record.avg_gold_diff_at_15)]}
    >
      Ø Gold @15 {signed(@record.avg_gold_diff_at_15)}
    </span>
    """
  end

  attr :version, :string, required: true
  attr :id, :string, default: nil
  attr :name, :string, required: true
  attr :size, :string, required: true

  defp champion_icon(assigns) do
    ~H"""
    <img
      :if={@id}
      src={DDragon.champion_icon_url(@version, @id)}
      alt={@name}
      class={[@size, "shrink-0 rounded-lg bg-slate-800"]}
    />
    <div
      :if={!@id}
      title={@name}
      class={[
        @size,
        "flex shrink-0 items-center justify-center rounded-lg bg-slate-800 text-xs text-slate-500"
      ]}
    >
      ?
    </div>
    """
  end

  attr :version, :string, required: true
  attr :spell, :map, required: true

  defp spell_icon(assigns) do
    ~H"""
    <img
      :if={@spell.image}
      src={"#{ddragon()}/cdn/#{@version}/img/spell/#{@spell.image}.png"}
      alt={@spell.name}
      title={@spell.name}
      class="h-5 w-5 rounded bg-slate-800"
    />
    <span
      :if={!@spell.image}
      title={@spell.name}
      class="block h-5 w-5 rounded bg-slate-800"
    />
    """
  end

  # -- Darstellungshelfer ----------------------------------------------------

  # Eigener Champion laut Spectator, Lane-Gegner bevorzugt aus dem Live-Client (Rolle).
  defp notes_matchup(game, snapshot) do
    fallback = game |> Matchups.opponents() |> Matchups.default_opponent()

    Notes.live_matchup(
      MatchupNotesComponent.snapshot_matchup(snapshot, fallback),
      {game.me.champion_id, fallback}
    )
  end

  defp ddragon, do: @ddragon

  defp team_label(%{mine?: true}, _with_me), do: "Dein Team"
  defp team_label(_team, true), do: "Gegner"
  defp team_label(%{side: :blue}, false), do: "Blaues Team"
  defp team_label(%{side: :red}, false), do: "Rotes Team"
  defp team_label(_team, false), do: "Team"

  defp side_label(:blue), do: "Blaue Seite"
  defp side_label(:red), do: "Rote Seite"
  defp side_label(_), do: ""

  defp heuristic_help(:smite), do: "Ihr habt beide Zerschmettern (Jungle gegen Jungle)."

  defp heuristic_help(:history),
    do: "Gegen diesen Champion hast du mit deinem aktuellen Champion am häufigsten gespielt."

  defp heuristic_help(_),
    do:
      "Mit Zerschmettern der gegnerische Jungler, sonst der Gegner, gegen den du mit deinem " <>
        "aktuellen Champion am häufigsten gespielt hast. Ohne eindeutige Daten keine Markierung."

  defp tier_label(%{tier: tier, rank: rank, league_points: lp}) do
    division = if tier in ~w(MASTER GRANDMASTER CHALLENGER), do: "", else: " #{rank}"
    "#{String.capitalize(tier || "")}#{division} · #{lp || 0} LP"
  end

  defp tier_class("IRON"), do: "text-stone-300"
  defp tier_class("BRONZE"), do: "text-amber-600"
  defp tier_class("SILVER"), do: "text-slate-200"
  defp tier_class("GOLD"), do: "text-yellow-300"
  defp tier_class("PLATINUM"), do: "text-teal-300"
  defp tier_class("EMERALD"), do: "text-emerald-300"
  defp tier_class("DIAMOND"), do: "text-sky-300"
  defp tier_class("MASTER"), do: "text-fuchsia-300"
  defp tier_class("GRANDMASTER"), do: "text-rose-300"
  defp tier_class("CHALLENGER"), do: "text-cyan-200"
  defp tier_class(_), do: "text-slate-300"

  defp win_rate_class(rate) when rate >= 60, do: "text-emerald-400"
  defp win_rate_class(rate) when rate >= 50, do: "text-slate-100"
  defp win_rate_class(_), do: "text-rose-400"

  defp gold_class(diff) when diff > 0, do: "text-emerald-400"
  defp gold_class(diff) when diff < 0, do: "text-rose-400"
  defp gold_class(_), do: "text-slate-400"

  defp signed(n) when n > 0, do: "+#{n}"
  defp signed(n), do: to_string(n)

  defp fmt(value) when is_float(value),
    do: value |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")

  defp fmt(value), do: to_string(value)

  defp points(n) when n >= 1_000_000, do: "#{fmt(Float.round(n / 1_000_000, 1))} Mio."
  defp points(n) when n >= 1_000, do: "#{div(n, 1_000)}k"
  defp points(n), do: to_string(n)

  defp clock(seconds) do
    "#{div(seconds, 60)}:#{seconds |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  defp not_in_game?({:error, :not_in_game}), do: true
  defp not_in_game?(_), do: false

  defp error_title({:error, :not_in_game}), do: "Nicht im Spiel"
  defp error_title({:error, :not_found}), do: "Beschwörer nicht gefunden"
  defp error_title({:error, :rate_limited}), do: "Zu viele Anfragen"
  defp error_title({:error, :invalid_riot_id}), do: "Ungültige Riot-ID"
  defp error_title({:error, :invalid_platform}), do: "Unbekannter Server"

  defp error_title({:error, reason}) when reason in [:unauthorized, :forbidden],
    do: "Problem mit dem API-Key"

  defp error_title(_), do: "Etwas ist schiefgelaufen"

  defp error_message({:error, :not_in_game}, riot_id, _platform),
    do: "#{riot_id} ist gerade in keinem Spiel. Starte ein Spiel und klicke auf „Aktualisieren“."

  defp error_message({:error, :not_found}, riot_id, platform),
    do:
      "#{riot_id} wurde auf #{String.upcase(platform)} nicht gefunden. Prüfe Name, Tag und Server."

  defp error_message({:error, :rate_limited}, _riot_id, _platform),
    do: "Das Rate-Limit der Riot-API ist erreicht. Bitte kurz warten und erneut aktualisieren."

  defp error_message({:error, :invalid_riot_id}, _riot_id, _platform),
    do: "Eine Riot-ID sieht so aus: Name#TAG (Name 3–16 Zeichen, Tag 2–5)."

  defp error_message({:error, :invalid_platform}, _riot_id, platform),
    do: "„#{platform}“ ist kein unterstützter Server."

  defp error_message({:error, reason}, _riot_id, _platform)
       when reason in [:unauthorized, :forbidden],
       do: "Der Riot-API-Key ist ungültig oder abgelaufen. Bitte RIOT_API_KEY neu setzen."

  defp error_message(_failure, _riot_id, _platform),
    do: "Die Riot-API ist nicht erreichbar. Bitte später erneut versuchen."
end
