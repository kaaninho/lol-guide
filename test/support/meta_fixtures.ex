defmodule ElixirLolCode.MetaFixtures do
  @moduledoc """
  Vollständiges 10-Spieler-Solo/Duo-Spiel (Roh-Match + Timeline im match-v5-Format) für
  die Meta-Auswertung. Die Riot-Fixtures in `fixtures/riot` haben nur zwei Teilnehmer.

  Team 100 (gewinnt): Garen TOP, LeeSin JUNGLE, Ahri MIDDLE, Jinx BOTTOM, Thresh UTILITY.
  Team 200: Chogath TOP, MonkeyKing JUNGLE, Zed MIDDLE, Lux BOTTOM, Morgana UTILITY.
  Teilnehmer `i` (1..10) hat die PUUID `"P<i>"`. Gold/CS/XP in den Frames steigen mit `i`,
  so ist jedes Lane-Duell Team 100 gegen Team 200 (`i` gegen `i + 5`) bei Minute 10:
  Gold −5000, CS −50, XP −500; bei Minute 15: Gold −7500, CS −75, XP −750.

  Items (Katalog `GameDataFake`): Ahri (P3) kauft 1056, 1058, 3020, 3089, 2003, 3157,
  4645, 6655 → fertig: 3089, 3157, 4645, 6655. Zed (P8) kauft 1058, 3089 → fertig: 3089.
  Alle anderen kaufen nur 1056. Skills: Ahri Q W E Q Q R Q E Q E R E E (→ Q>E>W),
  alle anderen keine.
  """

  @champions [
    {1, 100, "TOP", "Garen"},
    {2, 100, "JUNGLE", "LeeSin"},
    {3, 100, "MIDDLE", "Ahri"},
    {4, 100, "BOTTOM", "Jinx"},
    {5, 100, "UTILITY", "Thresh"},
    {6, 200, "TOP", "Chogath"},
    {7, 200, "JUNGLE", "MonkeyKing"},
    {8, 200, "MIDDLE", "Zed"},
    {9, 200, "BOTTOM", "Lux"},
    {10, 200, "UTILITY", "Morgana"}
  ]

  @doc """
  Roh-Match. Optionen: `match_id`, `queue_id` (420), `game_version` ("16.24.512.1"),
  `duration` (1800 s), `remake` (false), `positions` (`%{i => teamPosition}` überschreibt).
  """
  def match(opts \\ []) do
    match_id = Keyword.get(opts, :match_id, "EUW1_9000000001")
    positions = Keyword.get(opts, :positions, %{})

    %{
      "metadata" => %{"matchId" => match_id},
      "info" => %{
        "gameCreation" => 1_765_538_095_000,
        "gameStartTimestamp" => 1_765_538_100_000,
        "gameEndTimestamp" => 1_765_540_000_000,
        "gameDuration" => Keyword.get(opts, :duration, 1800),
        "gameVersion" => Keyword.get(opts, :game_version, "16.24.512.1"),
        "platformId" => "EUW1",
        "queueId" => Keyword.get(opts, :queue_id, 420),
        "participants" =>
          for {i, team, position, champion} <- @champions do
            participant(i, team, Map.get(positions, i, position), champion, opts)
          end
      }
    }
  end

  defp participant(i, team, position, champion, opts) do
    %{
      "puuid" => "P#{i}",
      "participantId" => i,
      "riotIdGameName" => "Player#{i}",
      "riotIdTagline" => "EUW",
      "championName" => champion,
      "teamPosition" => position,
      "teamId" => team,
      "win" => team == 100,
      "kills" => i,
      "deaths" => 10 - i,
      "assists" => 2 * i,
      "totalMinionsKilled" => 100 + i,
      "neutralMinionsKilled" => 0,
      "goldEarned" => 10_000 + i,
      "totalDamageDealtToChampions" => 20_000,
      "physicalDamageDealtToChampions" => if(i == 10, do: 0, else: 1000 * i),
      "magicDamageDealtToChampions" => if(i == 10, do: 0, else: 1000 * (10 - i)),
      "trueDamageDealtToChampions" => 0,
      "gameEndedInEarlySurrender" => Keyword.get(opts, :remake, false),
      "summoner1Id" => if(i == 2, do: 11, else: 14),
      "summoner2Id" => 4,
      "item0" => 3089,
      "item6" => 3363,
      "perks" => %{
        "styles" => [
          %{
            "description" => "primaryStyle",
            "style" => 8100,
            "selections" => [%{"perk" => if(team == 100, do: 8112, else: 8010)}]
          },
          %{"description" => "subStyle", "style" => 8200, "selections" => []}
        ]
      }
    }
  end

  @doc """
  Roh-Timeline mit Frames bei 0, 5, 10 und 15 Minuten (Option `until_ms`: nur Frames bis
  einschließlich dieses Zeitpunkts).
  """
  def timeline(opts \\ []) do
    until = Keyword.get(opts, :until_ms, 1_800_000)

    frames =
      for {minute, ts} <- [{0, 0}, {5, 300_000}, {10, 600_000}, {15, 900_000}], ts <= until do
        %{
          "timestamp" => ts,
          "participantFrames" =>
            Map.new(1..10, fn i -> {Integer.to_string(i), participant_frame(i, minute)} end),
          "events" => events(ts)
        }
      end

    %{
      "metadata" => %{"matchId" => Keyword.get(opts, :match_id, "EUW1_9000000001")},
      "info" => %{
        "frameInterval" => 60_000,
        "participants" => for(i <- 1..10, do: %{"participantId" => i, "puuid" => "P#{i}"}),
        "frames" => frames
      }
    }
  end

  defp participant_frame(i, minute) do
    %{
      "participantId" => i,
      "totalGold" => 500 + minute * 100 * i,
      "xp" => minute * 10 * i,
      "minionsKilled" => minute * i,
      "jungleMinionsKilled" => 0
    }
  end

  @ahri_items [1056, 1058, 3020, 3089, 2003, 3157, 4645, 6655]
  @ahri_skills [1, 2, 3, 1, 1, 4, 1, 3, 1, 3, 4, 3, 3]

  # Alle Events stehen im ersten Frame (Zeitstempel bestimmen die Reihenfolge).
  defp events(0) do
    starters =
      for i <- 1..10,
          do: %{
            "type" => "ITEM_PURCHASED",
            "timestamp" => 1000,
            "participantId" => i,
            "itemId" => 1056
          }

    ahri_items =
      for {item, n} <- Enum.with_index(tl(@ahri_items), 1) do
        %{
          "type" => "ITEM_PURCHASED",
          "timestamp" => 1000 + n * 60_000,
          "participantId" => 3,
          "itemId" => item
        }
      end

    zed_items =
      for {item, n} <- Enum.with_index([1058, 3089], 1) do
        %{
          "type" => "ITEM_PURCHASED",
          "timestamp" => 1000 + n * 90_000,
          "participantId" => 8,
          "itemId" => item
        }
      end

    ahri_skills =
      for {slot, n} <- Enum.with_index(@ahri_skills, 1) do
        %{
          "type" => "SKILL_LEVEL_UP",
          "timestamp" => n * 50_000,
          "participantId" => 3,
          "skillSlot" => slot,
          "levelUpType" => "NORMAL"
        }
      end

    starters ++ ahri_items ++ zed_items ++ ahri_skills
  end

  defp events(_ts), do: []

  # -- Aggregierte Zeilen für MetaStoreMemory (Lese-API, Mischung) --------------

  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Increment, MatchupStat}
  alias ElixirLolCode.Ports.MetaStore

  @doc "Zählt die Zeilen als EIN Increment (Patch/Liga aus der ersten Zeile)."
  @spec ingest_rows([ChampionStat.t() | MatchupStat.t() | BuildStat.t()]) :: :ok
  def ingest_rows([first | _] = rows) do
    :ok =
      MetaStore.impl().ingest(%Increment{
        match_id: "META_#{System.unique_integer([:positive])}",
        patch: first.patch,
        tier: first.tier,
        champion_stats: Enum.filter(rows, &match?(%ChampionStat{}, &1)),
        matchups: Enum.filter(rows, &match?(%MatchupStat{}, &1)),
        builds: Enum.filter(rows, &match?(%BuildStat{}, &1))
      })
  end

  @doc "Legt `n` leere gezählte Spiele an (für `patch_summary/0`, z. B. Pick-Raten)."
  @spec fill_summary(pos_integer(), String.t(), String.t()) :: :ok
  def fill_summary(n, patch \\ "16.24", tier \\ "GOLD") do
    for _ <- 1..n do
      :ok =
        MetaStore.impl().ingest(%Increment{
          match_id: "META_FILL_#{System.unique_integer([:positive])}",
          patch: patch,
          tier: tier
        })
    end

    :ok
  end

  @doc "Champion-Zeile; Felder per `opts` überschreibbar."
  def champion_stat(champion, role, games, wins, opts \\ []) do
    struct!(
      %ChampionStat{
        patch: Keyword.get(opts, :patch, "16.24"),
        tier: Keyword.get(opts, :tier, "GOLD"),
        champion: champion,
        role: role,
        games: games,
        wins: wins
      },
      Keyword.drop(opts, [:patch, :tier])
    )
  end

  @doc "Matchup-Zeile; Felder per `opts` überschreibbar."
  def matchup_stat(champion, role, opponent, games, wins, opts \\ []) do
    struct!(
      %MatchupStat{
        patch: Keyword.get(opts, :patch, "16.24"),
        tier: Keyword.get(opts, :tier, "GOLD"),
        champion: champion,
        role: role,
        opponent: opponent,
        games: games,
        wins: wins
      },
      Keyword.drop(opts, [:patch, :tier])
    )
  end

  @doc "Build-Zeile; Felder per `opts` überschreibbar (`opponent:` Default `\"\"`)."
  def build_stat(champion, role, kind, key, games, wins, opts \\ []) do
    struct!(
      %BuildStat{
        patch: Keyword.get(opts, :patch, "16.24"),
        tier: Keyword.get(opts, :tier, "GOLD"),
        champion: champion,
        role: role,
        kind: kind,
        key: key,
        games: games,
        wins: wins
      },
      Keyword.drop(opts, [:patch, :tier])
    )
  end
end
