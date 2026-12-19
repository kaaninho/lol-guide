defmodule ElixirLolCode.PickHelperTest do
  use ExUnit.Case, async: false

  import ElixirLolCode.InsightsFactory
  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.{MatchStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.{Meta, PickHelper}
  alias ElixirLolCode.PickHelper.Result

  setup do
    MatchStoreMemory.reset()
    MetaStoreMemory.reset()
    Meta.clear_cache()
    on_exit(&Meta.clear_cache/0)
    :ok
  end

  test "role defaults to the opponent's meta role; both lists come from own games and meta" do
    MatchStoreMemory.put_games(
      for i <- 1..4 do
        game(
          puuid: "me",
          champion_name: "Garen",
          team_position: "TOP",
          win: i <= 3,
          opponent_champion_name: "Yasuo"
        )
      end ++ [game(puuid: "me", champion_name: "Ahri", team_position: "MIDDLE")]
    )

    fill_summary(10)

    ingest_rows([
      champion_stat("Yasuo", "TOP", 300, 150),
      champion_stat("Yasuo", "MIDDLE", 100, 50),
      matchup_stat("Garen", "TOP", "Yasuo", 380, 198),
      matchup_stat("Malphite", "TOP", "Yasuo", 412, 231)
    ])

    assert %Result{role: "TOP", role_source: :meta, meta?: true} =
             result = PickHelper.suggest("me", "Yasuo")

    assert [%{champion: "Garen", own_games: 4, meta_games: 380}] = result.picks
    assert [%{champion: "Malphite", own_games: 0}] = result.counters

    assert %Result{role: "MIDDLE", role_source: :chosen, meta?: false, counters: []} =
             PickHelper.suggest("me", "Yasuo", role: "MIDDLE")
  end
end
