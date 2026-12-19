defmodule ElixirLolCode.DeathStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.DeathStore`-Adapter.

      use ElixirLolCode.DeathStoreContract, store: ElixirLolCode.Adapters.DeathStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig.
  """

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      import ElixirLolCode.DeathsFixtures, only: [death: 3, game_deaths: 2, game_deaths: 3]

      @death_store unquote(store)

      describe "contract: death store" do
        test "round-trips games with deaths exactly (deaths by time)" do
          full =
            game_deaths("EUW1_2", [
              death("EUW1_2", 20, traded: true, allies_nearby: 2, enemies: 3, team_id: 200),
              death("EUW1_2", 3,
                x: nil,
                y: nil,
                allies_nearby: nil,
                killer_champion: nil,
                enemies: 0
              )
            ])

          empty = game_deaths("EUW1_1", [])

          assert :ok = @death_store.store_game_deaths("PUUID-ME", [empty, full], [])

          assert [stored_full, ^empty] = @death_store.game_deaths("PUUID-ME", [])
          assert stored_full == %{full | deaths: Enum.sort_by(full.deaths, & &1.at_ms)}
        end

        test "processed_match_ids/1 includes skipped ids, per player; skipped are not returned" do
          assert @death_store.processed_match_ids("PUUID-ME") == MapSet.new()

          :ok =
            @death_store.store_game_deaths("PUUID-ME", [game_deaths("EUW1_1", [])], ["EUW1_SKIP"])

          :ok =
            @death_store.store_game_deaths("PUUID-B", [game_deaths("EUW1_2", [], "PUUID-B")], [])

          assert @death_store.processed_match_ids("PUUID-ME") ==
                   MapSet.new(["EUW1_1", "EUW1_SKIP"])

          assert @death_store.processed_match_ids("PUUID-B") == MapSet.new(["EUW1_2"])
          assert Enum.map(@death_store.game_deaths("PUUID-ME", []), & &1.match_id) == ["EUW1_1"]
        end

        test "storing is idempotent and never replaces" do
          :ok =
            @death_store.store_game_deaths(
              "PUUID-ME",
              [game_deaths("EUW1_1", [death("EUW1_1", 5, [])])],
              ["EUW1_SKIP"]
            )

          assert :ok =
                   @death_store.store_game_deaths(
                     "PUUID-ME",
                     [game_deaths("EUW1_1", [death("EUW1_1", 9, []), death("EUW1_1", 12, [])])],
                     ["EUW1_SKIP", "EUW1_SKIP"]
                   )

          assert [%{deaths: [%{at_ms: 310_000}]}] = @death_store.game_deaths("PUUID-ME", [])
          assert MapSet.size(@death_store.processed_match_ids("PUUID-ME")) == 2
          assert :ok = @death_store.store_game_deaths("PUUID-ME", [], [])
        end

        test "match_ids option restricts the result" do
          games = for n <- 1..3, do: game_deaths("EUW1_#{n}", [death("EUW1_#{n}", n, [])])
          :ok = @death_store.store_game_deaths("PUUID-ME", games, [])

          assert [%{match_id: "EUW1_2", deaths: [%{match_id: "EUW1_2"}]}] =
                   @death_store.game_deaths("PUUID-ME", match_ids: ["EUW1_2", "EUW1_X"])

          assert @death_store.game_deaths("PUUID-ME", match_ids: []) == []
          assert @death_store.game_deaths("PUUID-NOBODY", []) == []
        end
      end
    end
  end
end
