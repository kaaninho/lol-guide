defmodule ElixirLolCode.MatchupsTest do
  # Globale Memory-Adapter und StaticData-Cache → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.{BuildStoreMemory, LaneStoreMemory, MatchStoreMemory}
  alias ElixirLolCode.Matches.Core, as: MatchesCore
  alias ElixirLolCode.Matchups
  alias ElixirLolCode.Matchups.Card
  alias ElixirLolCode.StaticData

  @fixtures Path.expand("../support/fixtures/riot", __DIR__)

  setup do
    MatchStoreMemory.reset()
    LaneStoreMemory.reset()
    BuildStoreMemory.reset()
    StaticData.clear_cache()
    on_exit(&StaticData.clear_cache/0)
  end

  defp fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()

  defp store_fixture_match(n) do
    raw = fixture("match_EUW1_700000000#{n}.json")
    timeline = fixture("timeline_EUW1_700000000#{n}.json")
    {:ok, games} = MatchesCore.to_player_games(raw, timeline, "euw1")
    :ok = MatchStoreMemory.store_match(raw["metadata"]["matchId"], raw, timeline, games)
  end

  test "derives lane details and builds locally and builds the card" do
    store_fixture_match(1)
    store_fixture_match(2)

    assert %{card: %Card{} = card, static: static} = Matchups.card("PUUID-ME", "Ahri", "Zed")

    assert MapSet.size(LaneStoreMemory.derived_match_ids("PUUID-ME")) == 2
    assert MapSet.size(BuildStoreMemory.derived_match_ids("PUUID-ME")) == 2

    assert card.champion_label == "Ahri"
    assert card.opponent_label == "Zed"
    assert card.record.games == 1
    assert card.champion_record.games == 2
    assert card.sample == :small
    assert card.scope == :matchup
    assert card.deaths.lane_games == 1
    assert card.build.games == 1
    assert [%{label: "Elektrokution"}] = card.build.keystones
    assert static.version == "16.24.1"
    assert %{name: "Elektrokution"} = static.runes[8112]
  end

  test "falls back to the champion when the matchup was never played" do
    store_fixture_match(1)
    store_fixture_match(2)

    %{card: card} = Matchups.card("PUUID-ME", "Ahri", "MonkeyKing")

    assert card.sample == :none
    assert card.opponent_label == "Wukong"
    assert card.scope == :champion
    assert card.scope_games == 2
    assert card.build.games == 2
  end

  test "empty history" do
    %{card: card} = Matchups.card("PUUID-ME", "Ahri", "Zed")
    assert card.scope == :none
    assert card.champion_record.games == 0
  end
end
