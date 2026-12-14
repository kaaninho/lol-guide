defmodule ElixirLolCode.ProfilesTest do
  # MatchStoreMemory ist global → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.MatchStoreMemory
  alias ElixirLolCode.Profiles
  alias ElixirLolCode.Profiles.{Profile, RankedEntry}

  @fixtures Path.expand("../support/fixtures/riot", __DIR__)

  setup do
    ElixirLolCode.SyncTestHelpers.reset_sync!()
    :ok
  end

  describe "fetch_profile/2 with stored matches" do
    test "uses stored raw match JSON instead of asking Riot again" do
      # Gespeicherte Version von Match 1 mit anderem Champion: taucht sie im Profil auf,
      # kam das Match aus dem MatchStore und nicht vom (Fake-)Riot-Adapter.
      raw =
        Path.join(@fixtures, "match_EUW1_7000000001.json")
        |> File.read!()
        |> Jason.decode!()
        |> update_in(["info", "participants"], fn [me | rest] ->
          [Map.put(me, "championName", "StoredChamp") | rest]
        end)

      :ok = MatchStoreMemory.store_match("EUW1_7000000001", raw, nil, [])

      assert {:ok, profile} = Profiles.fetch_profile("Some Player#EUW", "euw1")
      champions = Enum.map(profile.matches, &{&1.match_id, &1.champion_name})

      assert {"EUW1_7000000001", "StoredChamp"} in champions
      assert {"EUW1_7000000002", "Ahri"} in champions
    end
  end

  describe "fetch_profile/2" do
    test "builds a profile from the fake adapter" do
      assert {:ok, %Profile{} = profile} = Profiles.fetch_profile("Some Player#EUW", "euw1")

      assert profile.puuid == "PUUID-ME"
      assert profile.game_name == "Some Player"
      assert profile.tag_line == "EUW"
      assert profile.platform == "euw1"
      assert profile.summoner_level == 312
      assert profile.profile_icon_id == 4568

      assert [
               %RankedEntry{queue: :solo_duo, tier: "GOLD", rank: "II"},
               %RankedEntry{queue: :flex}
             ] =
               profile.ranked

      assert Enum.map(profile.matches, & &1.match_id) ==
               ["EUW1_7000000002", "EUW1_7000000001", "EUW1_7000000003"]

      assert profile.stats.games == 2
      assert [%{champion_name: "Ahri"} | _] = profile.stats.top_champions
    end

    test "port errors are passed through" do
      assert Profiles.fetch_profile("Missing#EUW", "euw1") == {:error, :not_found}
      assert Profiles.fetch_profile("Limited#EUW", "euw1") == {:error, :rate_limited}
      assert Profiles.fetch_profile("Broken#EUW", "euw1") == {:error, {:http_error, 500}}
    end

    test "invalid riot id" do
      assert Profiles.fetch_profile("no-tag-here", "euw1") == {:error, :invalid_riot_id}
    end

    test "invalid platform" do
      assert Profiles.fetch_profile("Some Player#EUW", "moon1") == {:error, :invalid_platform}
    end
  end
end
