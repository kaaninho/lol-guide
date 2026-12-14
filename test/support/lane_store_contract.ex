defmodule ElixirLolCode.LaneStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.LaneStore`-Adapter.

      use ElixirLolCode.LaneStoreContract, store: ElixirLolCode.Adapters.LaneStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig.
  """

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      import ElixirLolCode.LaneDetailsFixtures, only: [lane_game: 2, fixture_game: 2]

      alias ElixirLolCode.LaneDetails.Core, as: LaneCore

      @lane_store unquote(store)

      describe "contract: lane store" do
        test "round-trips derived LaneGames exactly" do
          {game, timeline} = fixture_game(1, "PUUID-ME")
          {:ok, derived} = LaneCore.derive(game, timeline)

          synthetic =
            lane_game(7,
              gold_diffs: [10, -20, 30],
              deaths: [{6, 2}, %{at_ms: 1, x: nil, y: nil, killer_champion: nil, participants: 0}]
            )

          assert :ok = @lane_store.store_lane_games("PUUID-ME", [derived, synthetic], [])

          assert @lane_store.lane_games("PUUID-ME", []) == [synthetic, derived]
        end

        test "derived_match_ids/1 includes skipped ids, per player" do
          assert @lane_store.derived_match_ids("PUUID-ME") == MapSet.new()

          :ok = @lane_store.store_lane_games("PUUID-ME", [lane_game(1, [])], ["EUW1_SKIP"])
          :ok = @lane_store.store_lane_games("PUUID-B", [lane_game(2, puuid: "PUUID-B")], [])

          assert @lane_store.derived_match_ids("PUUID-ME") == MapSet.new(["EUW1_1", "EUW1_SKIP"])
          assert @lane_store.derived_match_ids("PUUID-B") == MapSet.new(["EUW1_2"])
          assert @lane_store.lane_games("PUUID-ME", []) == [lane_game(1, [])]
        end

        test "storing is idempotent and never replaces" do
          :ok = @lane_store.store_lane_games("PUUID-ME", [lane_game(1, [])], ["EUW1_SKIP"])

          assert :ok =
                   @lane_store.store_lane_games(
                     "PUUID-ME",
                     [lane_game(1, win: false)],
                     ["EUW1_SKIP", "EUW1_SKIP"]
                   )

          assert [%{win: true}] = @lane_store.lane_games("PUUID-ME", [])
          assert MapSet.size(@lane_store.derived_match_ids("PUUID-ME")) == 2
          assert :ok = @lane_store.store_lane_games("PUUID-ME", [], [])
        end

        test "ordered by ended_at desc, filtered by champion" do
          games = [
            lane_game(1, []),
            lane_game(3, champion_name: "Syndra"),
            lane_game(2, [])
          ]

          :ok = @lane_store.store_lane_games("PUUID-ME", games, [])

          assert Enum.map(@lane_store.lane_games("PUUID-ME", []), & &1.match_id) ==
                   ["EUW1_3", "EUW1_2", "EUW1_1"]

          assert Enum.map(
                   @lane_store.lane_games("PUUID-ME", champion_name: "Ahri"),
                   & &1.match_id
                 ) ==
                   ["EUW1_2", "EUW1_1"]

          assert @lane_store.lane_games("PUUID-NOBODY", []) == []
        end
      end
    end
  end
end
