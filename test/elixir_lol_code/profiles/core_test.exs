defmodule ElixirLolCode.Profiles.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Profiles.{Core, MatchSummary, Profile, RankedEntry, Stats}

  @fixtures Path.expand("../../support/fixtures/riot", __DIR__)
  @me "PUUID-ME"

  defp fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()

  defp match_fixture(n), do: fixture("match_EUW1_700000000#{n}.json")

  defp participant(overrides \\ %{}) do
    Map.merge(
      %{
        "puuid" => @me,
        "championName" => "Ahri",
        "win" => true,
        "kills" => 1,
        "deaths" => 1,
        "assists" => 1
      },
      overrides
    )
  end

  defp raw_match(info_overrides \\ %{}, participants \\ [participant()]) do
    %{
      "metadata" => %{"matchId" => "EUW1_1"},
      "info" =>
        Map.merge(
          %{
            "gameCreation" => 1_765_538_095_000,
            "gameDuration" => 1200,
            "gameEndTimestamp" => 1_765_540_000_000,
            "queueId" => 420,
            "participants" => participants
          },
          info_overrides
        )
    }
  end

  defp summary(attrs) do
    struct!(
      %MatchSummary{
        match_id: "X",
        champion_name: "Ahri",
        win: true,
        kills: 0,
        deaths: 0,
        assists: 0,
        remake: false
      },
      attrs
    )
  end

  describe "platforms/0" do
    test "lists all supported platforms in lowercase" do
      platforms = Core.platforms()

      for p <- ~w(euw1 eun1 tr1 ru me1 na1 br1 la1 la2 kr jp1 oc1 sg2 tw2 vn2) do
        assert p in platforms
      end

      assert length(platforms) == 15
      assert Enum.all?(platforms, &(&1 == String.downcase(&1)))
    end

    test "every platform has a region" do
      for p <- Core.platforms(), do: assert({:ok, _} = Core.region_for_platform(p))
    end
  end

  describe "region_for_platform/1" do
    test "maps platforms to routing regions" do
      assert Core.region_for_platform("euw1") == {:ok, "europe"}
      assert Core.region_for_platform("eun1") == {:ok, "europe"}
      assert Core.region_for_platform("tr1") == {:ok, "europe"}
      assert Core.region_for_platform("ru") == {:ok, "europe"}
      assert Core.region_for_platform("me1") == {:ok, "europe"}
      assert Core.region_for_platform("na1") == {:ok, "americas"}
      assert Core.region_for_platform("br1") == {:ok, "americas"}
      assert Core.region_for_platform("la1") == {:ok, "americas"}
      assert Core.region_for_platform("la2") == {:ok, "americas"}
      assert Core.region_for_platform("kr") == {:ok, "asia"}
      assert Core.region_for_platform("jp1") == {:ok, "asia"}
      assert Core.region_for_platform("oc1") == {:ok, "sea"}
      assert Core.region_for_platform("sg2") == {:ok, "sea"}
      assert Core.region_for_platform("tw2") == {:ok, "sea"}
      assert Core.region_for_platform("vn2") == {:ok, "sea"}
    end

    test "is case-insensitive" do
      assert Core.region_for_platform("EUW1") == {:ok, "europe"}
      assert Core.region_for_platform("Kr") == {:ok, "asia"}
    end

    test "rejects unknown platforms" do
      assert Core.region_for_platform("euw") == {:error, :invalid_platform}
      assert Core.region_for_platform("") == {:error, :invalid_platform}
      assert Core.region_for_platform("europe") == {:error, :invalid_platform}
      assert Core.region_for_platform(nil) == {:error, :invalid_platform}
    end
  end

  describe "parse_riot_id/1" do
    test "parses a valid riot id" do
      assert Core.parse_riot_id("Faker Fan#EUW") == {:ok, {"Faker Fan", "EUW"}}
    end

    test "trims whitespace around both parts" do
      assert Core.parse_riot_id("  Faker Fan  #  EUW ") == {:ok, {"Faker Fan", "EUW"}}
    end

    test "accepts unicode names and length boundaries" do
      assert Core.parse_riot_id("Größé#1234") == {:ok, {"Größé", "1234"}}
      assert Core.parse_riot_id("abc#EU") == {:ok, {"abc", "EU"}}
      name16 = String.duplicate("a", 16)
      assert Core.parse_riot_id(name16 <> "#ABCDE") == {:ok, {name16, "ABCDE"}}
    end

    test "rejects invalid riot ids" do
      for input <- [
            "",
            "NoHash",
            "#EUW",
            "Name#",
            "ab#EUW",
            String.duplicate("a", 17) <> "#EUW",
            "Name#E",
            "Name#ABCDEF",
            "Name#E-W",
            "Name#E W",
            "Na#me#EUW",
            "Name##EUW",
            "   #EUW"
          ] do
        assert Core.parse_riot_id(input) == {:error, :invalid_riot_id}, inspect(input)
      end
    end

    test "rejects non-string input" do
      assert Core.parse_riot_id(nil) == {:error, :invalid_riot_id}
    end
  end

  describe "to_ranked_entries/1" do
    test "converts fixture entries, solo/duo first" do
      assert [solo, flex] = Core.to_ranked_entries(fixture("league_entries.json"))

      assert %RankedEntry{
               queue: :solo_duo,
               tier: "GOLD",
               rank: "II",
               league_points: 67,
               wins: 54,
               losses: 46,
               win_rate: 54.0,
               hot_streak: true
             } = solo

      assert %RankedEntry{
               queue: :flex,
               tier: "SILVER",
               rank: "I",
               league_points: 12,
               wins: 7,
               losses: 9,
               win_rate: 43.8,
               hot_streak: false
             } = flex
    end

    test "orders other queues last and keeps their type" do
      entries = [
        %{"queueType" => "CHERRY", "wins" => 1, "losses" => 0},
        %{"queueType" => "RANKED_FLEX_SR", "wins" => 0, "losses" => 0},
        %{"queueType" => "RANKED_SOLO_5x5", "wins" => 2, "losses" => 1}
      ]

      assert [%{queue: :solo_duo}, %{queue: :flex}, %{queue: {:other, "CHERRY"}}] =
               Core.to_ranked_entries(entries)
    end

    test "zero games give 0.0 win rate; missing keys use defaults" do
      assert [entry] = Core.to_ranked_entries([%{"queueType" => "RANKED_SOLO_5x5"}])
      assert entry.wins == 0
      assert entry.losses == 0
      assert entry.win_rate == 0.0
      assert entry.hot_streak == false
      assert entry.tier == nil
    end

    test "rounds win rate to one decimal" do
      assert [%{win_rate: 33.3}] =
               Core.to_ranked_entries([
                 %{"queueType" => "RANKED_SOLO_5x5", "wins" => 1, "losses" => 2}
               ])
    end

    test "empty list" do
      assert Core.to_ranked_entries([]) == []
    end
  end

  describe "kda/3" do
    test "computes (K + A) / D" do
      assert Core.kda(8, 2, 11) == 9.5
      assert Core.kda(4, 7, 6) == 1.43
    end

    test "zero deaths divides by one" do
      assert Core.kda(5, 0, 3) == 8.0
    end

    test "always returns a float" do
      assert is_float(Core.kda(0, 0, 0))
      assert Core.kda(0, 0, 0) == 0.0
      assert is_float(Core.kda(2, 1, 2))
    end
  end

  describe "to_match_summary/2" do
    test "summarises fixture match 1 from my perspective" do
      assert {:ok, %MatchSummary{} = m} = Core.to_match_summary(match_fixture(1), @me)

      assert m.match_id == "EUW1_7000000001"
      assert m.queue_id == 420
      assert m.queue_name == "Ranked Solo/Duo"
      assert m.champion_name == "Ahri"
      assert m.champion_level == 16
      assert m.team_position == "MIDDLE"
      assert m.win == true
      assert {m.kills, m.deaths, m.assists} == {8, 2, 11}
      assert m.kda == 9.5
      assert m.cs == 202
      assert m.cs_per_minute == 6.6
      assert m.gold == 12450
      assert m.vision_score == 31
      assert m.duration_seconds == 1845
      assert m.ended_at == ~U[2025-12-12 11:46:40.000Z]
      assert m.remake == false
      assert m.items == [3157, 3020, 4645, 1058, 3089, 3363]
      assert m.summoner_spells == [4, 14]
    end

    test "picks the other participant when asked" do
      assert {:ok, m} = Core.to_match_summary(match_fixture(1), "PUUID-OTHER")
      assert m.champion_name == "Zed"
      assert m.win == false
    end

    test "detects remakes" do
      assert {:ok, m} = Core.to_match_summary(match_fixture(3), @me)
      assert m.remake == true
      assert m.queue_name == "Ranked Flex"
    end

    test "participant not found" do
      assert Core.to_match_summary(match_fixture(1), "NOPE") ==
               {:error, :participant_not_found}

      assert Core.to_match_summary(%{}, @me) == {:error, :participant_not_found}
      assert Core.to_match_summary(%{"info" => %{}}, @me) == {:error, :participant_not_found}
    end

    test "queue names" do
      for {id, name} <- [
            {420, "Ranked Solo/Duo"},
            {440, "Ranked Flex"},
            {400, "Normal Draft"},
            {430, "Normal Blind"},
            {490, "Quickplay"},
            {450, "ARAM"},
            {1700, "Arena"},
            {1900, "URF"},
            {9999, "Other"}
          ] do
        assert {:ok, %{queue_id: ^id, queue_name: ^name}} =
                 Core.to_match_summary(raw_match(%{"queueId" => id}), @me)
      end
    end

    test "missing queue id gives Other" do
      match = update_in(raw_match(), ["info"], &Map.delete(&1, "queueId"))
      assert {:ok, %{queue_name: "Other", queue_id: nil}} = Core.to_match_summary(match, @me)
    end

    test "old matches without gameEndTimestamp have gameDuration in ms" do
      match =
        raw_match(%{"gameDuration" => 1_800_000, "gameCreation" => 1_000_000_000_000})
        |> update_in(["info"], &Map.delete(&1, "gameEndTimestamp"))

      assert {:ok, m} = Core.to_match_summary(match, @me)
      assert m.duration_seconds == 1800
      assert m.ended_at == DateTime.from_unix!(1_000_000_000_000 + 1_800_000, :millisecond)
    end

    test "no timestamps at all gives nil ended_at" do
      match =
        update_in(raw_match(), ["info"], &Map.drop(&1, ["gameEndTimestamp", "gameCreation"]))

      assert {:ok, %{ended_at: nil}} = Core.to_match_summary(match, @me)
    end

    test "a minimal participant does not crash and gets defaults" do
      match = raw_match(%{}, [%{"puuid" => @me}])
      assert {:ok, m} = Core.to_match_summary(match, @me)

      assert {m.kills, m.deaths, m.assists} == {0, 0, 0}
      assert m.kda == 0.0
      assert m.cs == 0
      assert m.cs_per_minute == 0.0
      assert m.gold == 0
      assert m.vision_score == 0
      assert m.win == false
      assert m.remake == false
      assert m.items == []
      assert m.summoner_spells == []
      assert m.champion_name == ""
    end

    test "null values are treated as missing" do
      match = raw_match(%{}, [participant(%{"kills" => nil, "item0" => nil, "win" => nil})])
      assert {:ok, m} = Core.to_match_summary(match, @me)
      assert m.kills == 0
      assert m.items == []
      assert m.win == false
    end

    test "zero duration gives 0.0 cs per minute" do
      match = raw_match(%{"gameDuration" => 0}, [participant(%{"totalMinionsKilled" => 5})])
      assert {:ok, %{cs: 5, cs_per_minute: +0.0}} = Core.to_match_summary(match, @me)
    end

    test "zero deaths kda" do
      match = raw_match(%{}, [participant(%{"kills" => 3, "deaths" => 0, "assists" => 4})])
      assert {:ok, %{kda: 7.0}} = Core.to_match_summary(match, @me)
    end

    test "items keep order and drop empty slots" do
      p = participant(%{"item0" => 0, "item1" => 11, "item2" => 0, "item3" => 22, "item6" => 33})
      assert {:ok, %{items: [11, 22, 33]}} = Core.to_match_summary(raw_match(%{}, [p]), @me)
    end
  end

  describe "stats/1" do
    test "empty list gives defaults" do
      assert Core.stats([]) == %Stats{}
    end

    test "only remakes gives defaults" do
      assert Core.stats([summary(remake: true, kills: 5)]) == %Stats{}
    end

    test "aggregates fixture matches, ignoring the remake" do
      matches =
        for n <- 1..3 do
          {:ok, m} = Core.to_match_summary(match_fixture(n), @me)
          m
        end

      assert %Stats{
               games: 2,
               wins: 1,
               losses: 1,
               win_rate: 50.0,
               avg_kills: 6.0,
               avg_deaths: 4.5,
               avg_assists: 8.5,
               kda: 3.22,
               top_champions: [%{champion_name: "Ahri", games: 2, wins: 1}]
             } = Core.stats(matches)
    end

    test "kda over totals, zero deaths" do
      s = Core.stats([summary(kills: 3, assists: 1), summary(kills: 2, assists: 4)])
      assert s.kda == 10.0
      assert s.avg_deaths == 0.0
    end

    test "rounds averages and win rate to one decimal" do
      s =
        Core.stats([
          summary(win: true, kills: 1),
          summary(win: false, kills: 1),
          summary(win: false, kills: 2)
        ])

      assert s.win_rate == 33.3
      assert s.avg_kills == 1.3
      assert s.games == 3
      assert s.losses == 2
    end

    test "top champions: max 3, games desc, wins desc, name asc" do
      matches = [
        summary(champion_name: "Zed", win: true),
        summary(champion_name: "Zed", win: false),
        summary(champion_name: "Ahri", win: false),
        summary(champion_name: "Ahri", win: false),
        summary(champion_name: "Lux", win: true),
        summary(champion_name: "Annie", win: true),
        summary(champion_name: "Brand", win: false),
        summary(champion_name: "Lux", win: true, remake: true),
        summary(champion_name: "Lux", win: true, remake: true)
      ]

      assert Core.stats(matches).top_champions == [
               %{champion_name: "Zed", games: 2, wins: 1},
               %{champion_name: "Ahri", games: 2, wins: 0},
               %{champion_name: "Annie", games: 1, wins: 1}
             ]
    end
  end

  describe "build_profile/1" do
    defp input(overrides \\ %{}) do
      Map.merge(
        %{
          platform: "euw1",
          account: fixture("account.json"),
          summoner: fixture("summoner.json"),
          league_entries: fixture("league_entries.json"),
          raw_matches: [match_fixture(3), match_fixture(1), match_fixture(2)]
        },
        overrides
      )
    end

    test "builds the full profile from fixtures" do
      assert %Profile{} = profile = Core.build_profile(input())

      assert profile.puuid == @me
      assert profile.game_name == "Faker Fan"
      assert profile.tag_line == "EUW"
      assert profile.platform == "euw1"
      assert profile.summoner_level == 312
      assert profile.profile_icon_id == 4568
      assert [%{queue: :solo_duo}, %{queue: :flex}] = profile.ranked

      assert Enum.map(profile.matches, & &1.match_id) ==
               ["EUW1_7000000002", "EUW1_7000000001", "EUW1_7000000003"]

      assert profile.stats == Core.stats(profile.matches)
      assert profile.stats.games == 2
    end

    test "nil summoner gives nil level and icon" do
      profile = Core.build_profile(input(%{summoner: nil}))
      assert profile.summoner_level == nil
      assert profile.profile_icon_id == nil
    end

    test "drops matches without the player" do
      foreign = raw_match(%{}, [participant(%{"puuid" => "SOMEONE-ELSE"})])
      profile = Core.build_profile(input(%{raw_matches: [foreign, match_fixture(1)]}))
      assert Enum.map(profile.matches, & &1.match_id) == ["EUW1_7000000001"]
    end

    test "no matches and no league entries" do
      profile = Core.build_profile(input(%{raw_matches: [], league_entries: []}))
      assert profile.matches == []
      assert profile.ranked == []
      assert profile.stats == %Stats{}
    end
  end
end
