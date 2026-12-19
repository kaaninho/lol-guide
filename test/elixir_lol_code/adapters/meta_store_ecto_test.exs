defmodule ElixirLolCode.Adapters.MetaStoreEctoTest do
  use ElixirLolCode.DataCase, async: false
  use ElixirLolCode.MetaStoreContract, store: ElixirLolCode.Adapters.MetaStoreEcto

  alias ElixirLolCode.Adapters.MetaStoreEcto
  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Increment}

  test "a failing ingest rolls back the seen match id and all rows" do
    increment = meta_increment("EUW1_1")
    # Die letzte Build-Zeile lässt sich nicht speichern → das ganze Spiel wird zurückgerollt
    broken = %BuildStat{hd(increment.builds) | key: "broken", games: "not a number"}
    increment = %Increment{increment | builds: increment.builds ++ [broken]}

    assert {:error, _} = MetaStoreEcto.ingest(increment)

    assert MetaStoreEcto.seen_match_ids(["EUW1_1"]) == MapSet.new()
    assert MetaStoreEcto.champion_stats([]) == []
    assert MetaStoreEcto.matchup_stats([]) == []
    assert MetaStoreEcto.build_stats([]) == []

    # danach lässt sich dasselbe Spiel normal zählen
    assert :ok = MetaStoreEcto.ingest(meta_increment("EUW1_1"))
  end

  test "a duplicate does not add anything, not even new rows" do
    :ok = MetaStoreEcto.ingest(meta_increment("EUW1_1"))

    other = %Increment{
      meta_increment("EUW1_1")
      | champion_stats: [
          %ChampionStat{patch: "16.24", tier: "GOLD", champion: "Ahri", role: "MIDDLE", games: 1}
        ]
    }

    assert :duplicate = MetaStoreEcto.ingest(other)
    assert MetaStoreEcto.champion_stats(champion: "Ahri") == []
  end

  test "rows with the same key in one increment are added up" do
    increment = meta_increment("EUW1_1")
    [yasuo | _] = increment.champion_stats
    increment = %Increment{increment | champion_stats: [yasuo, yasuo]}

    :ok = MetaStoreEcto.ingest(increment)
    assert [%ChampionStat{games: 2, kills: 10}] = MetaStoreEcto.champion_stats(champion: "Yasuo")
  end

  test "an increment without rows only records the match" do
    :ok = MetaStoreEcto.ingest(%Increment{match_id: "EUW1_9", patch: "16.24", tier: "SILVER"})
    assert MetaStoreEcto.patch_summary() == [%{patch: "16.24", tier: "SILVER", games: 1}]
  end

  test "many rows in one game are inserted in chunks" do
    builds =
      for n <- 1..5_000 do
        %BuildStat{
          patch: "16.24",
          tier: "GOLD",
          champion: "Yasuo",
          role: "MIDDLE",
          kind: :core,
          key: "#{n}",
          games: 1,
          wins: 1
        }
      end

    :ok =
      MetaStoreEcto.ingest(%Increment{
        match_id: "EUW1_1",
        patch: "16.24",
        tier: "GOLD",
        builds: builds
      })

    assert length(MetaStoreEcto.build_stats(kind: :core)) == 5_000
  end

  test "seen_match_ids/1 with more ids than one IN list holds" do
    :ok = MetaStoreEcto.ingest(meta_increment("EUW1_1"))
    ids = ["EUW1_1" | for(n <- 2..2_500, do: "EUW1_#{n}")]
    assert MetaStoreEcto.seen_match_ids(ids) == MapSet.new(["EUW1_1"])
  end

  test "filters a table does not have are ignored" do
    :ok = MetaStoreEcto.ingest(meta_increment("EUW1_1"))

    assert length(MetaStoreEcto.champion_stats(champion: "Yasuo", opponent: "Zed", kind: :core)) ==
             1

    assert length(MetaStoreEcto.matchup_stats(champion: "Yasuo", kind: :core)) == 1
  end
end
