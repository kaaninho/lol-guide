defmodule ElixirLolCode.Dashboard.Core do
  @moduledoc """
  Functional Core der Übersichtsseite (`/`): alle Ableitungen aus bereits geladenen Daten.

  - `default_player/3` – welcher getrackte Spieler ist „mein“ Spieler?
  - `form/1` – Winrate der letzten 20 Spiele, aktuelle Serie, letztes Spiel
  - `top_hint/1` – wichtigster Hinweis aus einem `Insights.Report`
  - `top_champions/2` + `put_meta/2` – meistgespielte Mid/Top-Champions mit Meta-Stärke
  - `live/3`, `lane_opponent/2` – Live-Kachel aus einem `LiveClient.Snapshot`
  - `api_key_state/3` – Zustand des Riot-API-Keys aus vorhandenen Fehlerinfos
  - `ago/2` – „vor 5 Min.“

  Rein: keine Zeit, keine Konfiguration, kein IO – alles kommt als Argument.
  """

  alias ElixirLolCode.Dashboard.{ChampionRow, Form, Hint, Live}
  alias ElixirLolCode.Insights.{Report, Row}
  alias ElixirLolCode.LiveClient.Core, as: LiveClientCore
  alias ElixirLolCode.LiveClient.{Player, Snapshot}
  alias ElixirLolCode.Matches.{PlayerGame, TrackedPlayer}
  alias ElixirLolCode.Meta.ChampionView
  alias ElixirLolCode.MetaCrawl.Status, as: CrawlStatus
  alias ElixirLolCode.Sync.Status, as: SyncStatus

  @recent_games 20
  @champion_window 100
  @top_champions 5
  @lane_roles ~w(MIDDLE TOP)

  # Hinweis-Schwellen (Prozentpunkte unter/über der eigenen Gesamt-Winrate, Mindestspiele)
  @hint_min_report_games 20
  @hint_gap 8.0
  @hint_tilt_games 8
  @hint_session_games 8
  @hint_champion_games 10
  @hint_matchup_games 5
  @hint_matchup_max_rate 40.0

  @doc "Anzahl Spiele für die Form-Winrate."
  def recent_games, do: @recent_games

  # ---------------------------------------------------------------------------
  # Standardspieler
  # ---------------------------------------------------------------------------

  @doc """
  Wählt den Standardspieler aus den getrackten Spielern:

  1. der bevorzugte Spieler `preferred` (`"Name#TAG"`, Vergleich ohne Groß-/Kleinschreibung,
     optional nur auf `platform`), falls getrackt,
  2. sonst Spieler mit Auto-Sync vor den anderen, darunter der mit den meisten
     gespeicherten Spielen (`game_counts`: `%{puuid => anzahl}`), bei Gleichstand nach PUUID.

  `nil` ohne getrackte Spieler.
  """
  @spec default_player(
          [TrackedPlayer.t()],
          %{riot_id: String.t() | nil, platform: String.t() | nil} | nil,
          %{optional(String.t()) => non_neg_integer()}
        ) :: TrackedPlayer.t() | nil
  def default_player([], _preferred, _game_counts), do: nil

  def default_player(players, preferred, game_counts) do
    preferred_player(players, preferred) ||
      Enum.min_by(players, fn %TrackedPlayer{} = player ->
        {if(player.auto_sync, do: 0, else: 1), -Map.get(game_counts, player.puuid, 0),
         player.puuid}
      end)
  end

  defp preferred_player(players, %{riot_id: riot_id} = preferred) when is_binary(riot_id) do
    with [name, tag] <- riot_id |> String.split("#", parts: 2) |> Enum.map(&normalize/1) do
      platform = Map.get(preferred, :platform)

      Enum.find(players, fn player ->
        normalize(player.game_name) == name and normalize(player.tag_line) == tag and
          (platform in [nil, ""] or player.platform == platform)
      end)
    else
      _ -> nil
    end
  end

  defp preferred_player(_players, _preferred), do: nil

  defp normalize(nil), do: nil
  defp normalize(value), do: value |> String.trim() |> String.downcase()

  @doc "Riot-ID \"Name#TAG\" eines getrackten Spielers (ohne Tag nur der Name)."
  @spec riot_id(TrackedPlayer.t()) :: String.t()
  def riot_id(%TrackedPlayer{game_name: name, tag_line: tag}) when tag in [nil, ""],
    do: name || ""

  def riot_id(%TrackedPlayer{game_name: name, tag_line: tag}), do: "#{name}##{tag}"

  # ---------------------------------------------------------------------------
  # Form
  # ---------------------------------------------------------------------------

  @doc """
  Form aus den gespeicherten Spielen (neueste zuerst, wie `MatchStore.player_games/2`).
  Remakes zählen nicht. Die Reihenfolge wird zur Sicherheit nach `ended_at` hergestellt.
  """
  @spec form([PlayerGame.t()]) :: Form.t()
  def form(games) do
    played = games |> playable() |> newest_first()
    recent = Enum.take(played, @recent_games)
    wins = Enum.count(recent, &won?/1)

    %Form{
      recent_games: length(recent),
      recent_wins: wins,
      recent_win_rate: percent(wins, length(recent)),
      streak: streak(played),
      last_game: last_game(played),
      total_games: length(played)
    }
  end

  @doc "Aktuelle Serie (Spiele neueste zuerst, ohne Remakes) oder `nil` ohne Spiele."
  @spec streak([PlayerGame.t()]) :: Form.streak() | nil
  def streak([]), do: nil

  def streak([first | _] = games) do
    win? = won?(first)
    count = Enum.count(Enum.take_while(games, &(won?(&1) == win?)))
    %{kind: if(win?, do: :win, else: :loss), count: count}
  end

  defp last_game([]), do: nil

  defp last_game([game | _]) do
    %{
      champion: game.champion_name,
      opponent: game.opponent_champion_name,
      win: won?(game),
      kills: game.kills || 0,
      deaths: game.deaths || 0,
      assists: game.assists || 0,
      ended_at: game.ended_at || game.started_at
    }
  end

  # ---------------------------------------------------------------------------
  # Wichtigster Hinweis
  # ---------------------------------------------------------------------------

  @doc """
  Wichtigster Hinweis aus den Erkenntnissen: der Kandidat mit dem größten Abstand zur
  eigenen Gesamt-Winrate (mindestens #{@hint_gap} Punkte), `nil` bei weniger als
  #{@hint_min_report_games} Spielen oder ohne auffälligen Wert.

  Kandidaten: Tilt (Winrate nach 2+ Niederlagen in Folge, ab #{@hint_tilt_games} Spielen),
  lange Sessions (Spiel 4+, ab #{@hint_session_games}), stärkster Champion (ab
  #{@hint_champion_games} Spielen), schwächstes Matchup (ab #{@hint_matchup_games} Spielen,
  höchstens #{@hint_matchup_max_rate} %).
  """
  @spec top_hint(Report.t()) :: Hint.t() | nil
  def top_hint(%Report{games: games}) when games < @hint_min_report_games, do: nil

  def top_hint(%Report{} = report) do
    overall = report.win_rate

    [
      tilt_hint(report.tilt, overall),
      session_hint(report.sessions, overall),
      champion_hint(report.champion_pool, overall),
      matchup_hint(report.matchups, overall)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.filter(&(&1.score >= @hint_gap))
    |> Enum.max_by(& &1.score, fn -> nil end)
  end

  defp tilt_hint(rows, overall) do
    with {games, rate} <- merged(rows, &(&1.key >= 2)),
         true <- games >= @hint_tilt_games do
      %Hint{
        kind: :tilt,
        score: overall - rate,
        text:
          "Nach 2+ Niederlagen in Folge gewinnst du nur #{fmt(rate)} % (#{games} Spiele, " <>
            "sonst #{fmt(overall)} %) – dann lieber eine Pause machen."
      }
    else
      _ -> nil
    end
  end

  defp session_hint(rows, overall) do
    with {games, rate} <- merged(rows, &(&1.key >= 4)),
         true <- games >= @hint_session_games do
      %Hint{
        kind: :session,
        score: overall - rate,
        text:
          "Ab dem 4. Spiel einer Session gewinnst du nur #{fmt(rate)} % (#{games} Spiele, " <>
            "sonst #{fmt(overall)} %) – Sessions kürzer halten."
      }
    else
      _ -> nil
    end
  end

  defp champion_hint(rows, overall) do
    rows
    |> Enum.filter(&(&1.games >= @hint_champion_games))
    |> Enum.max_by(&{&1.win_rate, &1.games}, fn -> nil end)
    |> case do
      nil ->
        nil

      %Row{} = row ->
        %Hint{
          kind: :champion,
          score: row.win_rate - overall,
          text:
            "Mit #{row.label} gewinnst du #{fmt(row.win_rate)} % (#{row.games} Spiele) – " <>
              "dein stärkster Pick."
        }
    end
  end

  defp matchup_hint(rows, overall) do
    rows
    |> Enum.filter(&(&1.games >= @hint_matchup_games and &1.win_rate <= @hint_matchup_max_rate))
    |> Enum.min_by(&{&1.win_rate, -&1.games}, fn -> nil end)
    |> case do
      nil ->
        nil

      %Row{} = row ->
        %Hint{
          kind: :matchup,
          score: overall - row.win_rate,
          text:
            "#{row.label}: nur #{fmt(row.win_rate)} % in #{row.games} Spielen – " <>
              "dieses Matchup meiden oder gezielt üben."
        }
    end
  end

  defp merged(rows, filter) do
    case Enum.filter(rows, filter) do
      [] ->
        nil

      selected ->
        games = selected |> Enum.map(& &1.games) |> Enum.sum()
        wins = selected |> Enum.map(& &1.wins) |> Enum.sum()
        if games > 0, do: {games, percent(wins, games)}, else: nil
    end
  end

  # ---------------------------------------------------------------------------
  # Champions im Patch
  # ---------------------------------------------------------------------------

  @doc """
  Die #{@top_champions} meistgespielten eigenen Mid/Top-Champions aus den letzten
  #{@champion_window} Mid/Top-Spielen (ohne Remakes); Rolle = die damit meistgespielte.
  Sortierung: Spiele absteigend, dann Siege, dann Name. Option `limit`.
  """
  @spec top_champions([PlayerGame.t()], keyword()) :: [ChampionRow.t()]
  def top_champions(games, opts \\ []) do
    games
    |> playable()
    |> newest_first()
    |> Enum.filter(&(&1.team_position in @lane_roles and is_binary(&1.champion_name)))
    |> Enum.take(@champion_window)
    |> Enum.group_by(& &1.champion_name)
    |> Enum.map(fn {champion, group} ->
      wins = Enum.count(group, &won?/1)

      %ChampionRow{
        champion: champion,
        role: main_role(group),
        games: length(group),
        wins: wins,
        win_rate: percent(wins, length(group))
      }
    end)
    |> Enum.sort_by(&{-&1.games, -&1.wins, &1.champion})
    |> Enum.take(Keyword.get(opts, :limit, @top_champions))
  end

  defp main_role(group) do
    group
    |> Enum.frequencies_by(& &1.team_position)
    |> Enum.max_by(fn {role, count} -> {count, role} end)
    |> elem(0)
  end

  @doc """
  Hängt Meta-Werte an (`views`: `%{champion => ChampionView | nil}`). Stärke laut Meta;
  bei wenigen Meta-Spielen (`source.low_sample?`) keine Stärke.
  """
  @spec put_meta([ChampionRow.t()], %{optional(String.t()) => ChampionView.t() | nil}) ::
          [ChampionRow.t()]
  def put_meta(rows, views) do
    Enum.map(rows, fn row ->
      case Map.get(views, row.champion) do
        %ChampionView{} = view -> %{row | meta: view, strength: strength(view)}
        _ -> %{row | meta: nil, strength: nil}
      end
    end)
  end

  defp strength(%ChampionView{source: %{low_sample?: true}}), do: nil
  defp strength(%ChampionView{strength: strength}), do: strength

  @doc "Anzeigetext der Stärke im Patch."
  @spec strength_label(:strong | :average | :weak | nil) :: String.t()
  def strength_label(:strong), do: "stark im Patch"
  def strength_label(:average), do: "durchschnittlich"
  def strength_label(:weak), do: "schwach im Patch"
  def strength_label(_), do: "zu wenige Meta-Daten"

  # ---------------------------------------------------------------------------
  # Live
  # ---------------------------------------------------------------------------

  @doc """
  Live-Zustand aus dem Ergebnis von `LiveClient.snapshot/0` für die Riot-ID des
  Standardspielers. Jeder Fehler des Live-Clients gilt als „nicht im Spiel“.
  `games`: eigene gespeicherte Spiele (für den Lane-Gegner per Historie),
  `names`: Champion-Anzeigenamen.
  """
  @spec live({:ok, Snapshot.t()} | {:error, term()}, String.t(), [PlayerGame.t()], map()) ::
          Live.t()
  def live(result, riot_id, games, names \\ %{})

  def live({:ok, %Snapshot{me: %Player{} = me} = snapshot}, riot_id, games, names) do
    if LiveClientCore.belongs_to?(snapshot, riot_id) do
      {opponent, basis} =
        case lane_opponent(snapshot, games) do
          {%Player{} = player, basis} -> {player, basis}
          nil -> {nil, nil}
        end

      %Live{
        state: :in_game,
        champion: me.champion_id,
        champion_name: me.champion_name || display(names, me.champion_id),
        opponent: opponent && opponent.champion_id,
        opponent_name:
          opponent && (opponent.champion_name || display(names, opponent.champion_id)),
        opponent_basis: basis,
        position: me.position,
        game_time: snapshot.game_time || 0.0,
        level: snapshot.level || me.level || 0,
        kills: me.kills,
        deaths: me.deaths,
        assists: me.assists
      }
    else
      %Live{state: :other_player, other_riot_id: snapshot.active_riot_id}
    end
  end

  def live({:ok, %Snapshot{active_riot_id: active} = snapshot}, riot_id, _games, _names) do
    if active && LiveClientCore.belongs_to?(snapshot, riot_id),
      do: %Live{state: :not_in_game},
      else: %Live{state: :other_player, other_riot_id: active}
  end

  def live(_error, _riot_id, _games, _names), do: %Live{state: :not_in_game}

  @doc "Spielt der Spieler mit `riot_id` laut Ergebnis von `LiveClient.snapshot/0` gerade?"
  @spec playing?({:ok, Snapshot.t()} | {:error, term()}, String.t()) :: boolean()
  def playing?({:ok, %Snapshot{me: %Player{}} = snapshot}, riot_id),
    do: LiveClientCore.belongs_to?(snapshot, riot_id)

  def playing?(_result, _riot_id), do: false

  @doc """
  Lane-Gegner im laufenden Spiel: der Gegner mit derselben Rolle laut Client
  (`{player, :position}`), sonst unter den Gegnern der Champion, gegen den der Spieler laut
  Historie am häufigsten auf der Lane stand (`{player, :history}`), sonst `nil`.
  """
  @spec lane_opponent(Snapshot.t(), [PlayerGame.t()]) :: {Player.t(), :position | :history} | nil
  def lane_opponent(%Snapshot{me: %Player{position: position}, enemies: enemies}, games) do
    same_role =
      if position in [nil, "", "NONE"],
        do: [],
        else: Enum.filter(enemies, &(&1.position == position))

    case same_role do
      [player] -> {player, :position}
      _ -> history_opponent(enemies, games)
    end
  end

  def lane_opponent(_snapshot, _games), do: nil

  defp history_opponent(enemies, games) do
    counts =
      games
      |> playable()
      |> Enum.frequencies_by(& &1.opponent_champion_name)

    enemies
    |> Enum.filter(&is_binary(&1.champion_id))
    |> Enum.map(&{&1, Map.get(counts, &1.champion_id, 0)})
    |> Enum.filter(fn {_player, count} -> count > 0 end)
    |> Enum.max_by(fn {player, count} -> {count, player.champion_id} end, fn -> nil end)
    |> case do
      nil -> nil
      {player, _count} -> {player, :history}
    end
  end

  defp display(_names, nil), do: nil
  defp display(names, id), do: Map.get(names, id, id)

  # ---------------------------------------------------------------------------
  # Daten & Crawler
  # ---------------------------------------------------------------------------

  @doc """
  Zustand des Riot-API-Keys aus vorhandenen Infos:

  - `:missing` – kein Key konfiguriert (`RIOT_API_KEY` leer)
  - `:invalid` – der Sync des Spielers endete mit `:unauthorized`/`:forbidden` oder der
    Crawler meldet einen Key-Fehler (`last_error` nennt den API-Key)
  - `:ok` – sonst (kein Fehler bekannt)
  """
  @spec api_key_state(boolean(), CrawlStatus.t() | nil, SyncStatus.t() | nil) ::
          :missing | :invalid | :ok
  def api_key_state(false, _crawl, _sync), do: :missing

  def api_key_state(true, crawl, sync) do
    if key_error?(crawl) or key_error?(sync), do: :invalid, else: :ok
  end

  defp key_error?(%SyncStatus{state: :error, error: error}),
    do: error in [:unauthorized, :forbidden]

  defp key_error?(%CrawlStatus{state: :error, last_error: error}) when is_binary(error),
    do: String.contains?(error, "API-Key")

  defp key_error?(_status), do: false

  @doc """
  Zeitabstand als Text: `nil` → \"noch nie\", < 1 Min. → \"gerade eben\", dann Minuten,
  Stunden, Tage.
  """
  @spec ago(DateTime.t() | nil, DateTime.t()) :: String.t()
  def ago(nil, _now), do: "noch nie"

  def ago(%DateTime{} = at, %DateTime{} = now) do
    seconds = max(DateTime.diff(now, at, :second), 0)

    cond do
      seconds < 60 -> "gerade eben"
      seconds < 3600 -> "vor #{div(seconds, 60)} Min."
      seconds < 86_400 -> "vor #{div(seconds, 3600)} Std."
      seconds < 2 * 86_400 -> "vor 1 Tag"
      true -> "vor #{div(seconds, 86_400)} Tagen"
    end
  end

  # ---------------------------------------------------------------------------
  # Helfer
  # ---------------------------------------------------------------------------

  defp playable(games), do: Enum.reject(games, &(&1.remake == true))

  defp newest_first(games) do
    Enum.sort_by(
      games,
      fn game ->
        case game.ended_at || game.started_at do
          %DateTime{} = at -> DateTime.to_unix(at, :microsecond)
          nil -> 0
        end
      end,
      :desc
    )
  end

  defp won?(game), do: game.win == true

  defp percent(_part, 0), do: nil
  defp percent(part, total), do: Float.round(part / total * 100, 1)

  defp fmt(value) when is_float(value) do
    value |> Float.round(1) |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")
  end

  defp fmt(value), do: to_string(value)
end
