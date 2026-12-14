defmodule ElixirLolCode.ItemAdviceTest do
  # Globale Memory-Adapter und StaticData-Cache → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.{BuildStoreMemory, LiveClientFake, MatchStoreMemory}
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.EnemyTeamFixtures
  alias ElixirLolCode.{EnemyTeam, ItemAdvice}
  alias ElixirLolCode.LiveClient.Core, as: LiveCore
  alias ElixirLolCode.LiveClient.Snapshot
  alias ElixirLolCode.StaticData

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    StaticData.clear_cache()
    EnemyTeam.clear_cache()

    on_exit(fn ->
      StaticData.clear_cache()
      EnemyTeam.clear_cache()
    end)
  end

  defp build(n, champion, purchases, win) do
    %PlayerBuild{
      match_id: "EUW1_#{n}",
      puuid: "PUUID-ME",
      champion_name: champion,
      win: win,
      patch: "16.24",
      item_purchases: purchases
    }
  end

  test "advise/2 uses the stored builds of the current champion and static data" do
    :ok =
      BuildStoreMemory.store_builds(
        for(n <- 1..3, do: build(n, "Ahri", [6655, 4645, 3089], true)) ++
          [build(4, "Lux", [6655, 4645, 3157], true), build(5, "Ahri", [6655, 4645, 3157], false)]
      )

    {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())

    assert {:ok, advice} = ItemAdvice.advise("PUUID-ME", snapshot)
    assert advice.champion_games == 4
    assert %{key: 3089, label: "Rabadons Todeshaube"} = advice.next_item
    assert [%{key: 3157}] = advice.alternatives
    assert advice.version == "16.24.1"
    assert [%{item_id: 1026}] = advice.buy_now
  end

  test "advise/2 classifies enemy damage with the real profiles of the stored games" do
    {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())

    # Data Dragon: Zed/Wukong körperlich, Cho'Gath/Lux magisch → kein Schadens-Hinweis
    {:ok, advice} = ItemAdvice.advise("PUUID-ME", snapshot)
    assert Enum.map(advice.hints, & &1.kind) == [:anti_heal]

    # Laut gespeicherten Spielen machen alle vier körperlichen Schaden → Rüstung
    EnemyTeamFixtures.store_damage_matches(
      [
        {"Zed", 900, 0, 100},
        {"MonkeyKing", 900, 100, 0},
        {"Chogath", 800, 200, 0},
        {"Lux", 700, 300, 0}
      ],
      5
    )

    {:ok, advice} = ItemAdvice.advise("PUUID-ME", snapshot)
    assert Enum.map(advice.hints, & &1.kind) == [:anti_heal, :armor]
  end

  test "advise/2 without player and prepare/1 without stored games" do
    assert ItemAdvice.advise("PUUID-ME", %Snapshot{}) == {:error, :no_player}
    assert ItemAdvice.prepare("PUUID-ME") == {:ok, 0}
  end
end
