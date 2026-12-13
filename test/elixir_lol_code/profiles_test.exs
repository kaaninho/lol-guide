defmodule ElixirLolCode.ProfilesTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Profiles
  alias ElixirLolCode.Profiles.{Profile, RankedEntry}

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
