defmodule ElixirLolCode.Profiles.Core do
  @moduledoc """
  Functional Core für Beschwörer-Profile. Nur reine Funktionen.

  VERTRAG (Signaturen nicht ändern, Shell und Web verlassen sich darauf).
  """

  alias ElixirLolCode.Profiles.{MatchSummary, Profile, RankedEntry, Stats}

  @platform_regions [
    {"euw1", "europe"},
    {"eun1", "europe"},
    {"tr1", "europe"},
    {"ru", "europe"},
    {"me1", "europe"},
    {"na1", "americas"},
    {"br1", "americas"},
    {"la1", "americas"},
    {"la2", "americas"},
    {"kr", "asia"},
    {"jp1", "asia"},
    {"oc1", "sea"},
    {"sg2", "sea"},
    {"tw2", "sea"},
    {"vn2", "sea"}
  ]

  @platforms Enum.map(@platform_regions, &elem(&1, 0))
  @region_map Map.new(@platform_regions)

  @queue_names %{
    420 => "Ranked Solo/Duo",
    440 => "Ranked Flex",
    400 => "Normal Draft",
    430 => "Normal Blind",
    490 => "Quickplay",
    450 => "ARAM",
    1700 => "Arena",
    1900 => "URF"
  }

  @item_keys ~w(item0 item1 item2 item3 item4 item5 item6)

  @doc "Unterstützte Plattformen, z. B. [\"euw1\", \"eun1\", \"na1\", ...]."
  @spec platforms() :: [String.t()]
  def platforms, do: @platforms

  @doc ~s|Parst "Name#TAG" (Leerzeichen um # erlaubt, Name 3-16, Tag 2-5 Zeichen).|
  @spec parse_riot_id(String.t()) :: {:ok, {String.t(), String.t()}} | {:error, :invalid_riot_id}
  def parse_riot_id(input) when is_binary(input) do
    with [raw_name, raw_tag] <- String.split(input, "#"),
         name = String.trim(raw_name),
         tag = String.trim(raw_tag),
         true <- String.length(name) in 3..16,
         true <- Regex.match?(~r/\A[[:alnum:]]{2,5}\z/u, tag) do
      {:ok, {name, tag}}
    else
      _ -> {:error, :invalid_riot_id}
    end
  end

  def parse_riot_id(_input), do: {:error, :invalid_riot_id}

  @doc """
  Rohes account-v1-JSON → `%{puuid, game_name, tag_line}`. Fehlende Namen werden mit
  den gesuchten Werten aus `fallback` (`{game_name, tag_line}`) aufgefüllt.
  """
  @spec to_account(map(), {String.t(), String.t()}) ::
          {:ok, %{puuid: String.t(), game_name: String.t(), tag_line: String.t()}}
          | {:error, :invalid_account}
  def to_account(%{"puuid" => puuid} = raw, {game_name, tag_line}) when is_binary(puuid) do
    {:ok,
     %{
       puuid: puuid,
       game_name: get(raw, "gameName", game_name),
       tag_line: get(raw, "tagLine", tag_line)
     }}
  end

  def to_account(_raw, _fallback), do: {:error, :invalid_account}

  @doc """
  Welche Match-IDs müssen von Riot geladen werden, weil sie nicht in `stored`
  (Match-ID → Roh-JSON) liegen? Reihenfolge bleibt erhalten.
  """
  @spec missing_match_ids([String.t()], %{optional(String.t()) => map()}) :: [String.t()]
  def missing_match_ids(match_ids, stored) do
    Enum.reject(match_ids, &Map.has_key?(stored, &1))
  end

  @doc ~s|Plattform → Routing-Region, z. B. "euw1" → "europe".|
  @spec region_for_platform(String.t()) :: {:ok, String.t()} | {:error, :invalid_platform}
  def region_for_platform(platform) when is_binary(platform) do
    case Map.fetch(@region_map, platform |> String.trim() |> String.downcase()) do
      {:ok, region} -> {:ok, region}
      :error -> {:error, :invalid_platform}
    end
  end

  def region_for_platform(_platform), do: {:error, :invalid_platform}

  @doc "Rohe league-v4-Einträge → RankedEntries, sortiert Solo/Duo vor Flex vor Rest."
  @spec to_ranked_entries([map()]) :: [RankedEntry.t()]
  def to_ranked_entries(raw_entries) when is_list(raw_entries) do
    raw_entries
    |> Enum.filter(&is_map/1)
    |> Enum.map(&to_ranked_entry/1)
    |> Enum.with_index()
    |> Enum.sort_by(fn {entry, index} -> {queue_order(entry.queue), index} end)
    |> Enum.map(&elem(&1, 0))
  end

  def to_ranked_entries(_raw_entries), do: []

  defp to_ranked_entry(raw) do
    wins = get(raw, "wins", 0)
    losses = get(raw, "losses", 0)

    %RankedEntry{
      queue: queue_type(get(raw, "queueType", nil)),
      tier: get(raw, "tier", nil),
      rank: get(raw, "rank", nil),
      league_points: get(raw, "leaguePoints", nil),
      wins: wins,
      losses: losses,
      win_rate: percent(wins, wins + losses),
      hot_streak: get(raw, "hotStreak", false) == true
    }
  end

  defp queue_type("RANKED_SOLO_5x5"), do: :solo_duo
  defp queue_type("RANKED_FLEX_SR"), do: :flex
  defp queue_type(other), do: {:other, other}

  defp queue_order(:solo_duo), do: 0
  defp queue_order(:flex), do: 1
  defp queue_order(_), do: 2

  @doc """
  Rohes match-v5-Match → MatchSummary aus Sicht von `puuid`.
  `{:error, :participant_not_found}` wenn puuid nicht im Match ist.
  """
  @spec to_match_summary(map(), String.t()) ::
          {:ok, MatchSummary.t()} | {:error, :participant_not_found}
  def to_match_summary(raw_match, puuid) when is_map(raw_match) do
    info = get(raw_match, "info", %{})
    participants = get(info, "participants", [])

    case Enum.find(List.wrap(participants), &(is_map(&1) and Map.get(&1, "puuid") == puuid)) do
      nil -> {:error, :participant_not_found}
      participant -> {:ok, build_summary(raw_match, info, participant)}
    end
  end

  def to_match_summary(_raw_match, _puuid), do: {:error, :participant_not_found}

  defp build_summary(raw_match, info, p) do
    kills = get(p, "kills", 0)
    deaths = get(p, "deaths", 0)
    assists = get(p, "assists", 0)
    cs = get(p, "totalMinionsKilled", 0) + get(p, "neutralMinionsKilled", 0)
    duration = duration_seconds(info)
    queue_id = get(info, "queueId", nil)

    %MatchSummary{
      match_id: match_id(raw_match, info),
      game_version: get(info, "gameVersion", nil),
      queue_id: queue_id,
      queue_name: Map.get(@queue_names, queue_id, "Other"),
      champion_name: get(p, "championName", ""),
      champion_level: get(p, "champLevel", 0),
      team_position: get(p, "teamPosition", ""),
      win: get(p, "win", false) == true,
      kills: kills,
      deaths: deaths,
      assists: assists,
      kda: kda(kills, deaths, assists),
      cs: cs,
      cs_per_minute: per_minute(cs, duration),
      gold: get(p, "goldEarned", 0),
      vision_score: get(p, "visionScore", 0),
      duration_seconds: duration,
      ended_at: ended_at(info, duration),
      remake: get(p, "gameEndedInEarlySurrender", false) == true,
      items: @item_keys |> Enum.map(&get(p, &1, 0)) |> Enum.reject(&(&1 == 0)),
      summoner_spells:
        ["summoner1Id", "summoner2Id"] |> Enum.map(&get(p, &1, nil)) |> Enum.reject(&is_nil/1)
    }
  end

  defp match_id(raw_match, info) do
    metadata = get(raw_match, "metadata", %{})

    case get(metadata, "matchId", nil) do
      nil ->
        case {get(info, "platformId", nil), get(info, "gameId", nil)} do
          {platform, game_id} when is_binary(platform) and not is_nil(game_id) ->
            "#{platform}_#{game_id}"

          _ ->
            ""
        end

      id ->
        id
    end
  end

  # Ältere Matches ohne gameEndTimestamp liefern gameDuration in Millisekunden.
  defp duration_seconds(info) do
    duration = get(info, "gameDuration", 0)

    case get(info, "gameEndTimestamp", nil) do
      nil -> div(trunc(duration), 1000)
      _ -> trunc(duration)
    end
  end

  defp ended_at(info, duration) do
    ms =
      case {get(info, "gameEndTimestamp", nil), get(info, "gameCreation", nil)} do
        {end_ms, _} when is_integer(end_ms) -> end_ms
        {_, created_ms} when is_integer(created_ms) -> created_ms + duration * 1000
        _ -> nil
      end

    with ms when is_integer(ms) <- ms,
         {:ok, datetime} <- DateTime.from_unix(ms, :millisecond) do
      datetime
    else
      _ -> nil
    end
  end

  defp per_minute(_value, duration) when duration <= 0, do: 0.0
  defp per_minute(value, duration), do: Float.round(value * 60 / duration, 1)

  @doc "KDA = (K + A) / max(D, 1), auf 2 Stellen gerundet."
  @spec kda(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: float()
  def kda(kills, deaths, assists) do
    Float.round((kills + assists) / max(deaths, 1), 2)
  end

  @doc "Aggregiert Matches (Remakes ignoriert). top_champions: max. 3, nach Spielen absteigend."
  @spec stats([MatchSummary.t()]) :: Stats.t()
  def stats(matches) when is_list(matches) do
    case Enum.reject(matches, &(&1.remake == true)) do
      [] -> %Stats{}
      counted -> aggregate(counted)
    end
  end

  defp aggregate(matches) do
    games = length(matches)
    wins = Enum.count(matches, &(&1.win == true))
    kills = sum(matches, :kills)
    deaths = sum(matches, :deaths)
    assists = sum(matches, :assists)

    %Stats{
      games: games,
      wins: wins,
      losses: games - wins,
      win_rate: percent(wins, games),
      avg_kills: Float.round(kills / games, 1),
      avg_deaths: Float.round(deaths / games, 1),
      avg_assists: Float.round(assists / games, 1),
      kda: kda(kills, deaths, assists),
      top_champions: top_champions(matches)
    }
  end

  defp sum(matches, field), do: matches |> Enum.map(&(Map.get(&1, field) || 0)) |> Enum.sum()

  defp top_champions(matches) do
    matches
    |> Enum.group_by(& &1.champion_name)
    |> Enum.map(fn {name, games} ->
      %{champion_name: name, games: length(games), wins: Enum.count(games, &(&1.win == true))}
    end)
    |> Enum.sort_by(&{-&1.games, -&1.wins, &1.champion_name})
    |> Enum.take(3)
  end

  @doc """
  Baut das Profil aus rohen Daten. `raw_matches` in beliebiger Reihenfolge;
  Ergebnis-Matches sind nach `ended_at` absteigend sortiert, Matches ohne den
  Spieler werden verworfen. `game_version` = Spielversion des neuesten Matches (für Bild-URLs).
  """
  @spec build_profile(%{
          platform: String.t(),
          account: map(),
          summoner: map() | nil,
          league_entries: [map()],
          raw_matches: [map()]
        }) :: Profile.t()
  def build_profile(input) do
    account = Map.get(input, :account) || %{}
    summoner = Map.get(input, :summoner) || %{}
    puuid = get(account, "puuid", nil)

    matches =
      input
      |> Map.get(:raw_matches, [])
      |> List.wrap()
      |> Enum.flat_map(fn raw ->
        case to_match_summary(raw, puuid) do
          {:ok, summary} -> [summary]
          {:error, _} -> []
        end
      end)
      |> Enum.sort_by(&sort_key(&1.ended_at), :desc)

    %Profile{
      puuid: puuid,
      game_name: get(account, "gameName", nil),
      tag_line: get(account, "tagLine", nil),
      platform: Map.get(input, :platform),
      summoner_level: get(summoner, "summonerLevel", nil),
      profile_icon_id: get(summoner, "profileIconId", nil),
      game_version: newest_game_version(matches),
      ranked: to_ranked_entries(Map.get(input, :league_entries) || []),
      matches: matches,
      stats: stats(matches)
    }
  end

  # Matches ohne Endzeit landen am Ende.
  defp sort_key(nil), do: -1
  defp sort_key(%DateTime{} = dt), do: DateTime.to_unix(dt, :millisecond)

  # Wie Map.get/3, behandelt aber auch JSON-null als fehlend.
  # matches sind absteigend sortiert → erstes Match mit Version ist das neueste.
  defp newest_game_version(matches) do
    Enum.find_value(matches, & &1.game_version)
  end

  defp get(map, key, default) when is_map(map) do
    case Map.get(map, key) do
      nil -> default
      value -> value
    end
  end

  defp get(_not_a_map, _key, default), do: default

  defp percent(_part, 0), do: 0.0
  defp percent(part, total), do: Float.round(part * 100 / total, 1)
end
