defmodule ElixirLolCode.LiveGame.Core do
  @moduledoc """
  Functional Core für die Live-Spiel-Ansicht. Nur reine Funktionen.

  Baut aus dem rohen spectator-v5-JSON, den league-v4-Einträgen und Top-Masteries
  der Teilnehmer, der Champion-Key-Zuordnung (Data Dragon) und den gespeicherten
  `PlayerGame`s des gesuchten Spielers das View-Model `LiveGame.Game`.

  ## Lane-Gegner-Heuristik

  Spectator liefert KEINE Positionen. Der wahrscheinliche Lane-Gegner wird deshalb
  nur vorsichtig markiert (`lane_opponent/3`), Positionen werden nicht erfunden:

    1. Spielst du Zerschmettern (Smite, Zauber 11), ist dein Lane-Gegner der einzige
       Gegner mit Zerschmettern (Jungle gegen Jungle). Mehrere/keiner → keine Markierung.
    2. Sonst (Gegner mit Zerschmettern = Jungler, ausgenommen): der Gegner-Champion,
       gegen den du mit deinem aktuellen Champion laut gespeicherter Historie am
       häufigsten als Lane-Gegner gespielt hast (Gleichstand → mehr Spiele gegen den
       Champion insgesamt). Ohne solche Spiele oder bei echtem Gleichstand → keine Markierung.
  """

  alias ElixirLolCode.Champions.Core, as: Champions
  alias ElixirLolCode.LiveGame.{EnemyMatchup, Game, Mastery, Participant, Record, Spell, Team}
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Profiles.Core, as: Profiles

  @smite 11

  # Data-Dragon-Bildnamen (summoner.json) und deutsche Namen der Beschwörerzauber.
  @spells %{
    1 => {"Läuterung", "SummonerBoost"},
    3 => {"Erschöpfung", "SummonerExhaust"},
    4 => {"Blitz", "SummonerFlash"},
    6 => {"Geist", "SummonerHaste"},
    7 => {"Heilen", "SummonerHeal"},
    11 => {"Zerschmettern", "SummonerSmite"},
    12 => {"Teleportation", "SummonerTeleport"},
    13 => {"Klarheit", "SummonerMana"},
    14 => {"Entzünden", "SummonerDot"},
    21 => {"Barriere", "SummonerBarrier"},
    32 => {"Markieren", "SummonerSnowball"}
  }

  @queue_names %{
    0 => "Benutzerdefiniert",
    400 => "Normal Draft",
    420 => "Ranked Solo/Duo",
    430 => "Normal Blind",
    440 => "Ranked Flex",
    450 => "ARAM",
    480 => "Swiftplay",
    490 => "Quickplay",
    700 => "Clash",
    830 => "Koop vs. KI",
    840 => "Koop vs. KI",
    850 => "Koop vs. KI",
    900 => "ARURF",
    1700 => "Arena",
    1900 => "URF"
  }

  @type result :: {:ok, term()} | {:error, term()}

  @type input :: %{
          required(:puuid) => String.t(),
          required(:raw_game) => map(),
          optional(:platform) => String.t(),
          optional(:ranks) => %{optional(String.t()) => result()},
          optional(:masteries) => %{optional(String.t()) => result()},
          optional(:ids_by_key) => Champions.ids_by_key(),
          optional(:names) => Champions.names(),
          optional(:games) => [PlayerGame.t()],
          optional(:now) => DateTime.t()
        }

  @doc "PUUIDs aller menschlichen Teilnehmer (für Rang-/Mastery-Abfragen), in Spielreihenfolge."
  @spec puuids(term()) :: [String.t()]
  def puuids(%{"participants" => participants}) when is_list(participants) do
    for %{"puuid" => puuid} = p <- participants,
        is_binary(puuid) and puuid != "" and p["bot"] != true,
        uniq: true,
        do: puuid
  end

  def puuids(_raw_game), do: []

  @doc """
  Baut das View-Model. `ranks`/`masteries` sind `%{puuid => {:ok, roh} | {:error, grund}}`;
  fehlende oder fehlgeschlagene Einträge werden als `:error` bzw. `:skipped` markiert, der
  Rest wird trotzdem angezeigt. `now` dient nur der Spielzeit.
  """
  @spec build(input()) :: {:ok, Game.t()} | {:error, :invalid_game}
  def build(%{puuid: puuid, raw_game: %{"participants" => raw_participants} = raw} = input)
      when is_list(raw_participants) do
    ctx = %{
      puuid: puuid,
      ranks: Map.get(input, :ranks, %{}),
      masteries: Map.get(input, :masteries, %{}),
      ids_by_key: Map.get(input, :ids_by_key, %{}),
      names: Map.get(input, :names, %{})
    }

    participants =
      for p <- raw_participants, is_map(p), is_integer(p["teamId"]), do: participant(p, ctx)

    me = Enum.find(participants, & &1.me?)
    games = input |> Map.get(:games, []) |> Enum.reject(&(&1.remake == true))
    {duration, started_at} = timing(raw, Map.get(input, :now))
    queue_id = int(raw["gameQueueConfigId"])

    matchups = enemy_matchups(me, participants, games)
    {lane_puuid, heuristic} = lane_opponent(me, Enum.map(matchups, & &1.enemy), games)

    {:ok,
     %Game{
       game_id: raw["gameId"],
       queue_id: queue_id,
       queue_name: queue_name(queue_id, raw["gameMode"]),
       game_mode: raw["gameMode"],
       platform: Map.get(input, :platform),
       started_at: started_at,
       duration_seconds: duration,
       me: me,
       lane_heuristic: heuristic,
       teams: teams(participants, me),
       enemy_matchups:
         Enum.map(matchups, fn m ->
           %{m | likely_lane_opponent?: lane_puuid != nil and m.enemy.puuid == lane_puuid}
         end)
     }}
  end

  def build(_input), do: {:error, :invalid_game}

  @doc """
  Eigene Bilanz gegen `opponent_champion` als Lane-Gegner; mit `my_champion` nur Spiele
  mit diesem eigenen Champion. IDs werden ohne Groß-/Kleinschreibung verglichen
  (Riot schreibt z. B. "FiddleSticks", Data Dragon "Fiddlesticks"). Remakes zählen nicht.
  """
  @spec record([PlayerGame.t()], String.t() | nil, String.t() | nil) :: Record.t()
  def record(games, opponent_champion, my_champion \\ nil)
  def record(_games, nil, _my_champion), do: %Record{}

  def record(games, opponent_champion, my_champion) do
    games
    |> Enum.filter(fn g ->
      g.remake != true and same_champion?(g.opponent_champion_name, opponent_champion) and
        (my_champion == nil or same_champion?(g.champion_name, my_champion))
    end)
    |> to_record()
  end

  @doc """
  Wahrscheinlicher Lane-Gegner nach der Heuristik im Moduldoc:
  `{puuid, :smite | :history}` oder `{nil, nil}`.
  """
  @spec lane_opponent(Participant.t() | nil, [Participant.t()], [PlayerGame.t()]) ::
          {String.t() | nil, :smite | :history | nil}
  def lane_opponent(nil, _enemies, _games), do: {nil, nil}

  def lane_opponent(%Participant{smite?: true}, enemies, _games) do
    case Enum.filter(enemies, & &1.smite?) do
      [%Participant{puuid: puuid}] when is_binary(puuid) -> {puuid, :smite}
      _ -> {nil, nil}
    end
  end

  def lane_opponent(%Participant{} = me, enemies, games) do
    ranked =
      enemies
      |> Enum.reject(& &1.smite?)
      |> Enum.map(fn enemy ->
        mine = record(games, enemy.champion_id, me.champion_id).games
        all = record(games, enemy.champion_id).games
        {enemy, {mine, all}}
      end)
      |> Enum.sort_by(&elem(&1, 1), :desc)

    case ranked do
      [{enemy, {mine, _} = best}, {_, second} | _] when mine > 0 and best > second ->
        {enemy.puuid, :history}

      [{enemy, {mine, _}}] when mine > 0 ->
        {enemy.puuid, :history}

      _ ->
        {nil, nil}
    end
  end

  @doc "Queue-Name zu `gameQueueConfigId` (Fallback: Spielmodus bzw. \"Andere\")."
  @spec queue_name(integer() | nil, String.t() | nil) :: String.t()
  def queue_name(queue_id, game_mode \\ nil) do
    Map.get(@queue_names, queue_id) || game_mode_label(game_mode)
  end

  defp game_mode_label(mode) when is_binary(mode) and mode != "", do: mode
  defp game_mode_label(_mode), do: "Andere"

  @doc "Beschwörerzauber-ID → `Spell` (unbekannte IDs ohne Bild)."
  @spec spell(integer()) :: Spell.t()
  def spell(id) do
    case Map.get(@spells, id) do
      {name, image} -> %Spell{id: id, name: name, image: image}
      nil -> %Spell{id: id, name: "Zauber #{id}", image: nil}
    end
  end

  # -- Teilnehmer --------------------------------------------------------------

  defp participant(raw, ctx) do
    key = int(raw["championId"])
    champion_id = Champions.id_for_key(ctx.ids_by_key, key)
    spell_ids = Enum.filter([raw["spell1Id"], raw["spell2Id"]], &is_integer/1)
    puuid = if is_binary(raw["puuid"]) and raw["puuid"] != "", do: raw["puuid"]
    {game_name, tag_line} = split_riot_id(raw["riotId"])
    {rank_status, solo_rank} = rank(Map.get(ctx.ranks, puuid))
    {mastery_status, masteries} = masteries(Map.get(ctx.masteries, puuid), ctx)

    %Participant{
      puuid: puuid,
      team_id: raw["teamId"],
      game_name: game_name,
      tag_line: tag_line,
      champion_key: key,
      champion_id: champion_id,
      champion_name: champion_label(ctx.names, champion_id, key),
      me?: puuid != nil and puuid == ctx.puuid,
      bot?: raw["bot"] == true,
      smite?: @smite in spell_ids,
      spells: Enum.map(spell_ids, &spell/1),
      solo_rank: solo_rank,
      rank_status: rank_status,
      masteries: masteries,
      mastery_status: mastery_status
    }
  end

  defp rank(nil), do: {:skipped, nil}

  defp rank({:ok, entries}) when is_list(entries) do
    {:ok, entries |> Profiles.to_ranked_entries() |> Enum.find(&(&1.queue == :solo_duo))}
  end

  defp rank(_error), do: {:error, nil}

  defp masteries(nil, _ctx), do: {:skipped, []}

  defp masteries({:ok, raw}, ctx) when is_list(raw) do
    list =
      for %{"championId" => key} = m <- raw, is_integer(key) do
        champion_id = Champions.id_for_key(ctx.ids_by_key, key)

        %Mastery{
          champion_key: key,
          champion_id: champion_id,
          champion_name: champion_label(ctx.names, champion_id, key),
          level: non_neg(m["championLevel"]),
          points: non_neg(m["championPoints"])
        }
      end

    {:ok, list |> Enum.sort_by(& &1.points, :desc) |> Enum.take(3)}
  end

  defp masteries(_error, _ctx), do: {:error, []}

  defp champion_label(_names, nil, nil), do: "Unbekannter Champion"
  defp champion_label(_names, nil, key), do: "Champion #{key}"
  defp champion_label(names, id, _key), do: Champions.display_name(names, id)

  defp split_riot_id(riot_id) when is_binary(riot_id) do
    case String.split(riot_id, "#") do
      [name] ->
        {name, nil}

      parts ->
        {parts |> Enum.drop(-1) |> Enum.join("#"), List.last(parts)}
    end
  end

  defp split_riot_id(_riot_id), do: {nil, nil}

  # -- Teams & Matchups ---------------------------------------------------------

  defp teams(participants, me) do
    my_team = me && me.team_id

    participants
    |> Enum.group_by(& &1.team_id)
    |> Enum.map(fn {team_id, members} ->
      %Team{
        team_id: team_id,
        side: side(team_id),
        mine?: team_id == my_team,
        participants: members
      }
    end)
    |> Enum.sort_by(&{not &1.mine?, &1.team_id})
  end

  defp side(100), do: :blue
  defp side(200), do: :red
  defp side(_), do: :other

  defp enemy_matchups(nil, _participants, _games), do: []

  defp enemy_matchups(me, participants, games) do
    for enemy <- participants, enemy.team_id != me.team_id do
      %EnemyMatchup{
        enemy: enemy,
        vs_champion: record(games, enemy.champion_id),
        with_my_champion: record(games, enemy.champion_id, me.champion_id)
      }
    end
  end

  defp to_record(games) do
    wins = Enum.count(games, &(&1.win == true))
    total = length(games)
    diffs = for %{gold_diff_at_15: diff} <- games, is_integer(diff), do: diff

    %Record{
      games: total,
      wins: wins,
      losses: total - wins,
      win_rate: percent(wins, total),
      avg_gold_diff_at_15: average(diffs),
      gold_diff_games: length(diffs)
    }
  end

  defp same_champion?(a, b) when is_binary(a) and is_binary(b),
    do: String.downcase(a) == String.downcase(b)

  defp same_champion?(_a, _b), do: false

  # -- Zeit -----------------------------------------------------------------------

  # gameStartTime ist 0, solange das Spiel lädt; dann gameLength (Sekunden) nehmen.
  defp timing(raw, now) do
    start_ms = raw["gameStartTime"]
    length = non_neg(raw["gameLength"])

    case {start_ms, now} do
      {ms, %DateTime{}} when is_integer(ms) and ms > 0 ->
        started_at = DateTime.from_unix!(div(ms, 1000))
        {max(DateTime.diff(now, started_at, :second), 0), started_at}

      {ms, _} when is_integer(ms) and ms > 0 ->
        {length, DateTime.from_unix!(div(ms, 1000))}

      _ ->
        {length, nil}
    end
  end

  # -- Helfer -----------------------------------------------------------------------

  defp int(value) when is_integer(value), do: value
  defp int(_value), do: nil

  defp non_neg(value) when is_integer(value) and value >= 0, do: value
  defp non_neg(_value), do: 0

  defp percent(_part, 0), do: 0.0
  defp percent(part, total), do: Float.round(part * 100 / total, 1)

  defp average([]), do: nil
  defp average(values), do: round(Enum.sum(values) / length(values))
end
