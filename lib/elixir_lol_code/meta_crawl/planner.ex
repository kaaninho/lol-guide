defmodule ElixirLolCode.MetaCrawl.Planner do
  @moduledoc """
  Imperative Shell: entscheidet, WAS der Meta-Crawler lädt. Entscheidungen trifft
  `MetaCrawl.Planner.Core`, hier nur Laden, Riot-Aufrufe und Speichern.

  - `plan/1` füllt die Warteschlange (`CrawlStore`) auf und macht dabei höchstens
    5 Riot-Anfragen, damit der Runner zwischendurch Spiele lädt:
    1. Sind zu wenige breite (z. B. noch unbekannte) Spieler fällig: EINE Ranglisten-Seite
       (league-v4, Silber/Gold reihum) holen und die Spieler anlegen.
    2. Für bis zu 4 fällige Spieler die Match-IDs der letzten 14 Tage holen (Solo/Duo,
       höchstens 20), bereits gezählte weglassen und einreihen. Welcher Spieler dran ist,
       entscheidet das Kontingent gezielt/breit (`pool_share`, siehe Core).
    Einzelne Fehler werden protokolliert; `{:error, :rate_limited}` beendet die Runde sofort.
  - `feedback/3` lernt aus einem ausgewerteten Spiel (Rolle/Champion des Quell-Spielers)
    und passt dessen Priorität (und ggf. `next_crawl_at`) an. Unbekannte Mid/Top-Mitspieler
    der Lobby nimmt es sofort als gezielte Spieler auf (Liga des Quell-Spielers, sofort fällig).

  Zustand im `CrawlStore`: `"ladder"` (Ranglisten-Cursor), `"mix"` (eingereihte Spiele je
  Klasse), `"pool"` (Champion-Pool des Nutzers, 1 h gecacht).

  Alle Riot-Aufrufe laufen mit Priorität `:background` beim Rate-Limiter (der Aufrufer,
  `MetaCrawl.Runner`, setzt sie im Prozess).

  Config `:meta_crawl`: `platform`, `region`, `tiers`, `pool_share`.
  """

  require Logger

  alias ElixirLolCode.MetaCrawl.{MatchJob, Player}
  alias ElixirLolCode.MetaCrawl.Planner.Core
  alias ElixirLolCode.Ports.{CrawlStore, MatchStore, MetaStore, RiotApi}

  @max_requests 5
  @max_players 4
  @due_limit 200
  @min_broad_due 5
  @ids_per_player 20
  @days_back 14
  @solo_queue 420
  @pool_max_age 3_600
  @pool_games_per_player 300

  @typedoc "Was ein ausgewertetes Spiel über einen Teilnehmer verrät."
  @type participant :: %{puuid: String.t(), role: String.t() | nil, champion: String.t()}

  @doc "Füllt die Warteschlange auf. Gibt die Zahl neu eingereihter Spiele zurück."
  @spec plan(now :: DateTime.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def plan(%DateTime{} = now) do
    config = config()
    due = due_players(now)

    case refill_ladder(due, config) do
      {:error, :rate_limited} = error ->
        error

      {:ok, requests, refreshed?} ->
        due = if refreshed?, do: due_players(now), else: due
        crawl_players(due, min(@max_players, @max_requests - requests), now, config)
    end
  end

  # Fällige Spieler beider Klassen getrennt holen: Sonst füllen die (durch die Lobby-Aufnahme
  # sehr vielen) gezielten Spieler das Limit allein, und breite kämen nie mehr dran.
  defp due_players(now) do
    store = CrawlStore.impl()
    per_class = div(@due_limit, 2)

    store.due_players_in(now, Core.targeted_priorities(), per_class) ++
      store.due_players_in(now, Core.broad_priorities(), per_class)
  end

  @doc "Lernt aus einem ausgewerteten Spiel (Teilnehmer mit Rolle und Champion)."
  @spec feedback(MatchJob.t(), [participant()], now :: DateTime.t()) :: :ok
  def feedback(%MatchJob{source_puuid: puuid} = job, participants, %DateTime{} = now)
      when is_list(participants) do
    store = CrawlStore.impl()
    pool = pool(now)
    source = if is_binary(puuid), do: store.get_player(puuid)

    with %Player{} = player <- source,
         %{} = participant <- Enum.find(participants, &(Map.get(&1, :puuid) == puuid)) do
      store.update_player(Core.learn(player, participant, pool))
    end

    add_lobby_players(job, source, participants, pool)
    :ok
  end

  # Mid/Top-Mitspieler aus derselben Lobby sofort als gezielte Spieler aufnehmen – sonst
  # entstünden gezielte Spieler nur durch `learn/3` und wären erst nach 24 h wieder dran.
  # Bekannte Spieler bleiben unverändert (ihre Liga stammt aus der Rangliste).
  defp add_lobby_players(job, source, participants, pool) do
    store = CrawlStore.impl()

    new =
      job
      |> Core.lobby_players(source, participants, pool, config().platform)
      |> Enum.reject(&store.get_player(&1.puuid))

    if new != [] do
      store.upsert_players(new)
      Enum.each(new, &store.update_player/1)
    end
  end

  # -- Rangliste ---------------------------------------------------------------

  # {:ok, verbrauchte Anfragen, neue Spieler?} | {:error, :rate_limited}
  defp refill_ladder(due, config) do
    cursor = CrawlStore.impl().get_state("ladder")

    with true <- Core.need_ladder?(due, @min_broad_due),
         {_tier, _division, _page} = request <- Core.next_ladder_request(cursor, config.tiers) do
      fetch_ladder(request, cursor, config)
    else
      _no_ladder -> {:ok, 0, false}
    end
  end

  defp fetch_ladder({tier, division, page} = request, cursor, config) do
    store = CrawlStore.impl()

    case RiotApi.impl().league_entries_by_tier(config.platform, tier, division, page) do
      {:ok, entries} when is_list(entries) ->
        store.upsert_players(Core.ladder_players(entries, config.platform))
        next = Core.advance_ladder(cursor, config.tiers, request, length(entries))
        store.put_state("ladder", next)
        {:ok, 1, entries != []}

      {:error, :rate_limited} = error ->
        error

      other ->
        Logger.warning(
          "MetaCrawl.Planner: Rangliste #{tier} #{division} Seite #{page}: #{inspect(other)}"
        )

        store.put_state("ladder", Core.skip_ladder(cursor, config.tiers))
        {:ok, 1, false}
    end
  end

  # -- Match-Listen --------------------------------------------------------------

  defp crawl_players(due, slots, now, config) do
    store = CrawlStore.impl()
    {result, mix} = crawl_loop(due, slots, store.get_state("mix"), 0, now, config)
    if mix, do: store.put_state("mix", mix)
    result
  end

  defp crawl_loop(_due, slots, mix, total, _now, _config) when slots <= 0,
    do: {{:ok, total}, mix}

  defp crawl_loop(due, slots, mix, total, now, config) do
    case Core.pick_player(due, mix, config.pool_share) do
      nil ->
        {{:ok, total}, mix}

      {player, class} ->
        rest = Enum.reject(due, &(&1.puuid == player.puuid))

        case crawl_player(player, now, config) do
          {:ok, added} ->
            mix = Core.record_mix(mix, class, added)
            crawl_loop(rest, slots - 1, mix, total + added, now, config)

          :error ->
            crawl_loop(rest, slots - 1, mix, total, now, config)

          {:error, :rate_limited} = error ->
            {error, mix}
        end
    end
  end

  defp crawl_player(%Player{} = player, now, config) do
    store = CrawlStore.impl()

    opts = %{
      start: 0,
      count: @ids_per_player,
      queue: @solo_queue,
      start_time: Core.start_time(now, @days_back)
    }

    case RiotApi.impl().match_ids_page(player.puuid, config.region, opts) do
      {:ok, ids} when is_list(ids) ->
        seen = MetaStore.impl().seen_match_ids(ids)
        added = store.enqueue_matches(Core.jobs(ids, seen, player, config.region))
        store.update_player(Core.crawled(current(player), :ok, now))
        {:ok, added}

      {:error, :rate_limited} = error ->
        error

      other ->
        Logger.warning("MetaCrawl.Planner: Match-IDs #{player.puuid}: #{inspect(other)}")
        store.update_player(Core.crawled(current(player), :error, now))
        :error
    end
  end

  # Frisch lesen, falls `feedback/3` den Spieler seit `due_players` geändert hat.
  defp current(%Player{puuid: puuid} = player),
    do: CrawlStore.impl().get_player(puuid) || player

  # -- Champion-Pool -------------------------------------------------------------

  defp pool(now) do
    store = CrawlStore.impl()
    cached = store.get_state("pool")

    if Core.pool_fresh?(cached, now, @pool_max_age) do
      cached["champions"]
    else
      champions = load_pool()
      store.put_state("pool", Core.pool_state(champions, now))
      champions
    end
  end

  defp load_pool do
    match_store = MatchStore.impl()

    match_store.list_tracked_players([])
    |> Enum.flat_map(
      &match_store.player_games(&1.puuid, queue_id: @solo_queue, limit: @pool_games_per_player)
    )
    |> Core.champion_pool()
  end

  defp config do
    config = Application.get_env(:elixir_lol_code, :meta_crawl, [])

    %{
      platform: Keyword.get(config, :platform, "euw1"),
      region: Keyword.get(config, :region, "europe"),
      tiers: Keyword.get(config, :tiers, ~w(SILVER GOLD)),
      pool_share: Keyword.get(config, :pool_share, 0.5)
    }
  end
end
