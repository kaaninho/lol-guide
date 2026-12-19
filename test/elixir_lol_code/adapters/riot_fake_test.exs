defmodule ElixirLolCode.Adapters.RiotFakeTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Adapters.RiotFake

  defp page(opts), do: RiotFake.match_ids_page("p", "europe", Map.merge(%{start: 0}, opts))

  test "match_ids_page pages over match_ids.json" do
    assert {:ok, ["EUW1_7000000002", "EUW1_7000000001"]} = page(%{count: 2})
    assert {:ok, ["EUW1_7000000003"]} = page(%{start: 2, count: 2})
    assert {:ok, []} = page(%{start: 3, count: 2})
  end

  test "league_entries_by_tier reads the page fixture, past the last page it is empty" do
    assert {:ok, [%{"puuid" => "PUUID-LADDER-1"} | _]} =
             RiotFake.league_entries_by_tier("euw1", "SILVER", "IV", 1)

    assert {:ok, []} = RiotFake.league_entries_by_tier("euw1", "SILVER", "IV", 2)
    assert {:error, :rate_limited} = RiotFake.league_entries_by_tier("euw1", "LIMITED", "I", 1)

    assert {:error, {:http_error, 500}} =
             RiotFake.league_entries_by_tier("euw1", "BROKEN", "I", 1)
  end

  test "match_ids_page filters by queue" do
    assert {:ok, ["EUW1_7000000002", "EUW1_7000000001"]} = page(%{count: 100, queue: 420})
    assert {:ok, ["EUW1_7000000003"]} = page(%{count: 100, queue: 440})
    assert {:ok, ["EUW1_7000000001"]} = page(%{start: 1, count: 100, queue: 420})
  end

  test "active_game reads active_game_<puuid>.json, otherwise the player is not in game" do
    assert {:ok, %{"gameQueueConfigId" => 420, "participants" => participants}} =
             RiotFake.active_game("PUUID-ME", "euw1")

    assert length(participants) == 10
    assert {:error, :not_found} = RiotFake.active_game("PUUID-OFFLINE", "euw1")
    assert {:error, :rate_limited} = RiotFake.active_game("PUUID-LIVE-LIMITED", "euw1")
  end

  test "champion_masteries_top takes count entries and errors on demand" do
    assert {:ok, [%{"championId" => 103, "puuid" => "p"}, %{}, %{}]} =
             RiotFake.champion_masteries_top("p", "euw1", 3)

    assert {:error, {:http_error, 500}} =
             RiotFake.champion_masteries_top("PUUID-MASTERY-BROKEN", "euw1", 3)
  end

  test "champion_mastery_by_champion finds the champion or returns :not_found" do
    assert {:ok, %{"championId" => 238, "championPoints" => 31_050, "puuid" => "p"}} =
             RiotFake.champion_mastery_by_champion("p", "euw1", 238)

    assert {:error, :not_found} = RiotFake.champion_mastery_by_champion("p", "euw1", 1)

    assert {:error, {:http_error, 500}} =
             RiotFake.champion_mastery_by_champion("PUUID-MASTERY-BROKEN", "euw1", 238)
  end

  test "timeline reads the fixture or returns :not_found" do
    assert {:ok, %{}} = RiotFake.timeline("EUW1_7000000001", "europe")
    assert {:error, :not_found} = RiotFake.timeline("EUW1_7000000003", "europe")
  end
end
