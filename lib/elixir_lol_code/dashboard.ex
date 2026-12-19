defmodule ElixirLolCode.Dashboard do
  @moduledoc """
  Imperative Shell der Übersichtsseite (`/`): sammelt aus den vorhandenen Shells und Ports
  zusammen, was die Kacheln brauchen. Entscheidungen trifft `Dashboard.Core`.

  Keine Riot-Anfragen: Spiele, Rangverlauf, Builds und Meta kommen aus der lokalen
  Datenbank, das Live-Spiel aus der Live Client Data API auf diesem PC
  (`https://127.0.0.1:2999`), Crawler- und Sync-Status aus den laufenden Prozessen.

  - `default_player/0` – der Standardspieler (Config `:dashboard, default_player`,
    sonst Auto-Sync-Spieler mit den meisten Spielen)
  - `overview/1` – Form, Rang, wichtigster Hinweis, Champions im Patch
  - `live/2`, `matchup/3` – Live-Kachel
  - `data_status/1`, `budget/1`, `crawl_status/0`, `pause_crawler/0`, `resume_crawler/0`,
    `subscribe/1` – Kachel „Daten & Crawler“
  """

  require Logger

  alias ElixirLolCode.{Champions, ItemAdvice, LiveClient, Matchups, Meta, MetaCrawl}
  alias ElixirLolCode.{RankHistory, Sync}
  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.Dashboard.{ChampionRow, Core, Form, Hint, Live}
  alias ElixirLolCode.Insights.Core, as: InsightsCore
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Ports.{BuildStore, MatchStore}
  alias ElixirLolCode.RankHistory.Chart

  @queue_id 420
  @fallback_version "16.24.1"

  @type overview :: %{
          form: Form.t(),
          hint: Hint.t() | nil,
          rank: Chart.t(),
          champions: [ChampionRow.t()],
          names: %{optional(String.t()) => String.t()},
          version: String.t()
        }

  @doc """
  Der Standardspieler: der in `config :elixir_lol_code, :dashboard, default_player:
  "Name#TAG"` (+ `default_platform`) genannte, falls getrackt, sonst siehe
  `Dashboard.Core.default_player/3`. `nil` ohne getrackte Spieler.
  """
  @spec default_player() :: TrackedPlayer.t() | nil
  def default_player do
    store = MatchStore.impl()
    players = store.list_tracked_players([])
    config = Application.get_env(:elixir_lol_code, :dashboard, [])

    preferred = %{
      riot_id: Keyword.get(config, :default_player),
      platform: Keyword.get(config, :default_platform)
    }

    counts = Map.new(players, &{&1.puuid, store.count_player_games(&1.puuid, [])})
    Core.default_player(players, preferred, counts)
  end

  @doc "Riot-ID \"Name#TAG\" des Spielers."
  @spec riot_id(TrackedPlayer.t()) :: String.t()
  defdelegate riot_id(player), to: Core

  @doc "Getrackter Spieler neu aus dem Store (z. B. für `last_synced_at` nach einem Sync)."
  @spec reload_player(TrackedPlayer.t()) :: TrackedPlayer.t()
  def reload_player(%TrackedPlayer{puuid: puuid} = player),
    do: MatchStore.impl().get_tracked_player(puuid) || player

  # ---------------------------------------------------------------------------
  # Form + Champions
  # ---------------------------------------------------------------------------

  @doc """
  Form, Rangverlauf (Solo/Duo), wichtigster Hinweis und die Champions im Patch – aus
  einem einzigen Laden der gespeicherten Spiele.
  """
  @spec overview(String.t()) :: overview()
  def overview(puuid) do
    games = MatchStore.impl().player_games(puuid, queue_id: @queue_id)
    names = Champions.names()

    rows = Core.top_champions(games)
    views = Map.new(rows, &{&1.champion, Meta.champion_strength(&1.champion, &1.role)})

    %{
      form: Core.form(games),
      hint: games |> InsightsCore.report(champion_names: names) |> Core.top_hint(),
      rank: RankHistory.chart(puuid, :solo_duo),
      champions: Core.put_meta(rows, views),
      names: names,
      version: version(puuid)
    }
  end

  defp version(puuid) do
    puuid
    |> BuildStore.impl().builds([])
    |> BuildsCore.ddragon_version(default_version())
  end

  # ---------------------------------------------------------------------------
  # Live
  # ---------------------------------------------------------------------------

  @doc """
  Live-Zustand für den Spieler (Live Client Data API, keine Riot-Anfrage). Fehler des
  Live-Clients gelten als „nicht im Spiel“. Im Spiel kommt die Item-Empfehlung
  (`ItemAdvice`) dazu; Option `prepare: true` leitet vorher fehlende Builds ab (einmal pro
  Seitenaufruf genügt).
  """
  @spec live(TrackedPlayer.t(), keyword()) :: Live.t()
  def live(%TrackedPlayer{puuid: puuid} = player, opts \\ []) do
    result = safe_snapshot()
    riot_id = riot_id(player)

    if Core.playing?(result, riot_id) do
      {:ok, snapshot} = result
      names = Champions.names()
      if Keyword.get(opts, :prepare, false), do: ItemAdvice.prepare(puuid)

      # Gespeicherte Spiele nur laden, wenn der Client keine passende Rolle liefert.
      live =
        case Core.live(result, riot_id, [], names) do
          %Live{opponent: nil} ->
            games = MatchStore.impl().player_games(puuid, queue_id: @queue_id)
            Core.live(result, riot_id, games, names)

          live ->
            live
        end

      %{live | advice: advice(puuid, snapshot)}
    else
      Core.live(result, riot_id, [], %{})
    end
  end

  defp safe_snapshot do
    LiveClient.snapshot()
  rescue
    exception -> {:error, {:exception, Exception.message(exception)}}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  defp advice(puuid, snapshot) do
    case ItemAdvice.advise(puuid, snapshot) do
      {:ok, advice} -> advice
      {:error, _reason} -> nil
    end
  rescue
    exception ->
      Logger.warning("Dashboard: item advice failed: #{Exception.message(exception)}")
      nil
  end

  @doc """
  Matchup-Winrate eigener Champion gegen Lane-Gegner: eigene Bilanz und Meta (gemischt),
  aus `Matchups.card/3` (lokal). `nil`, wenn ein Champion fehlt.
  """
  @spec matchup(String.t(), String.t() | nil, String.t() | nil) ::
          %{record: ElixirLolCode.LiveGame.Record.t(), meta: map() | nil} | nil
  def matchup(puuid, champion, opponent) when is_binary(champion) and is_binary(opponent) do
    %{card: card} = Matchups.card(puuid, champion, opponent)
    %{record: card.record, meta: card.meta}
  end

  def matchup(_puuid, _champion, _opponent), do: nil

  # ---------------------------------------------------------------------------
  # Daten & Crawler
  # ---------------------------------------------------------------------------

  @doc """
  Sync-Status des Spielers, Riot-Kontingent und ob ein API-Key konfiguriert ist.
  (Der Crawler-Status kommt getrennt über `crawl_status/0`, weil er Datenbank-Zähler liest.)
  """
  @spec data_status(TrackedPlayer.t()) :: %{
          sync: Sync.Status.t(),
          budget: ElixirLolCode.RateLimit.Budget.t() | nil,
          key_configured?: boolean()
        }
  def data_status(%TrackedPlayer{puuid: puuid}) do
    %{sync: Sync.status(puuid), budget: budget(puuid), key_configured?: key_configured?()}
  end

  @doc "Riot-Anfragekontingent des Hosts, über den der Spieler synchronisiert wird."
  @spec budget(String.t()) :: ElixirLolCode.RateLimit.Budget.t() | nil
  def budget(puuid) do
    Sync.request_budget(puuid)
  catch
    :exit, _reason -> nil
  end

  @doc "Zustand des Meta-Crawlers (`MetaCrawl.status/0`)."
  @spec crawl_status() :: ElixirLolCode.MetaCrawl.Status.t()
  defdelegate crawl_status, to: MetaCrawl, as: :status

  @doc "Crawler pausieren."
  @spec pause_crawler() :: :ok
  defdelegate pause_crawler, to: MetaCrawl, as: :pause

  @doc "Crawler fortsetzen."
  @spec resume_crawler() :: :ok
  defdelegate resume_crawler, to: MetaCrawl, as: :resume

  @doc "API-Key-Zustand (siehe `Dashboard.Core.api_key_state/3`)."
  @spec api_key_state(boolean(), ElixirLolCode.MetaCrawl.Status.t() | nil, Sync.Status.t() | nil) ::
          :missing | :invalid | :ok
  defdelegate api_key_state(configured?, crawl, sync), to: Core

  @doc "Abonniert Sync-Status des Spielers (`{:sync_status, _}`) und Crawler (`{:meta_crawl, _}`)."
  @spec subscribe(TrackedPlayer.t()) :: :ok
  def subscribe(%TrackedPlayer{puuid: puuid}) do
    :ok = Sync.subscribe(puuid)
    :ok = MetaCrawl.subscribe()
    :ok
  end

  @doc "Zeitabstand als Text relativ zu `now` (Default: jetzt, siehe `Dashboard.Core.ago/2`)."
  @spec ago(DateTime.t() | nil, DateTime.t() | nil) :: String.t()
  def ago(at, now \\ nil), do: Core.ago(at, now || DateTime.utc_now())

  @doc "Anzeigetext der Stärke im Patch (siehe `Dashboard.Core.strength_label/1`)."
  @spec strength_label(atom() | nil) :: String.t()
  defdelegate strength_label(strength), to: Core

  defp key_configured? do
    case Application.get_env(:elixir_lol_code, :riot_api_key) do
      key when is_binary(key) -> String.trim(key) != ""
      _ -> false
    end
  end

  defp default_version,
    do: Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)
end
