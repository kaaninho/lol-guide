defmodule ElixirLolCode.PatchDiffTest do
  # Globale Memory-Adapter und Meta-Cache → nicht async.
  use ExUnit.Case, async: false

  import ElixirLolCode.InsightsFactory
  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.{MatchStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.{Meta, PatchDiff, StaticData}
  alias ElixirLolCode.PatchDiff.{BuildShift, ChampionDiff, MatchupShift, Overview}

  setup do
    MatchStoreMemory.reset()
    MetaStoreMemory.reset()
    Meta.clear_cache()
    StaticData.clear_cache()
    on_exit(&Meta.clear_cache/0)
    :ok
  end

  defp seed_two_patches do
    ingest_rows([
      champion_stat("Ahri", "MIDDLE", 300, 180, patch: "16.24", kills: 900, deaths: 600),
      champion_stat("Ahri", "TOP", 5, 1, patch: "16.24"),
      matchup_stat("Ahri", "MIDDLE", "Zed", 60, 42, patch: "16.24"),
      build_stat("Ahri", "MIDDLE", :core, "6655-3089-3157", 60, 36, patch: "16.24"),
      build_stat("Ahri", "MIDDLE", :core, "3152-3089-3157", 30, 15, patch: "16.24"),
      build_stat("Ahri", "MIDDLE", :core, "6655-3089-3157", 40, 30,
        patch: "16.24",
        opponent: "Zed"
      )
    ])

    ingest_rows([
      champion_stat("Ahri", "MIDDLE", 300, 135, patch: "16.23", tier: "SILVER"),
      matchup_stat("Ahri", "MIDDLE", "Zed", 60, 24, patch: "16.23", tier: "SILVER"),
      build_stat("Ahri", "MIDDLE", :core, "3152-3089-3157", 50, 25,
        patch: "16.23",
        tier: "SILVER"
      )
    ])

    fill_summary(500, "16.24", "GOLD")
    fill_summary(400, "16.23", "SILVER")
  end

  test "champion/2 compares the current with the previous patch" do
    seed_two_patches()

    assert %ChampionDiff{
             champion: "Ahri",
             role: "MIDDLE",
             status: :ok,
             current_patch: "16.24",
             previous_patch: "16.23",
             win_rate_delta: 15.0,
             trend: :up,
             builds: [%BuildShift{kind: :core, changed?: true} | _],
             matchups: [%MatchupShift{opponent: "Zed", delta: 30.0}]
           } = diff = PatchDiff.champion("Ahri")

    assert diff.current.games == 300
    assert diff.previous.games == 300
    # matchup-spezifische Builds zählen nicht mit
    assert hd(diff.builds).current.games == 60
    assert PatchDiff.champion("Ahri", "MIDDLE").win_rate_delta == 15.0
  end

  test "champion/2 without data and with only one patch" do
    assert PatchDiff.champion("Ahri") == nil
    assert PatchDiff.champion(nil) == nil

    ingest_rows([champion_stat("Ahri", "MIDDLE", 40, 20)])
    Meta.clear_cache()

    assert %ChampionDiff{status: :only_one_patch, trend: :too_few, previous: nil} =
             PatchDiff.champion("Ahri", "MIDDLE")
  end

  test "for_player/1 uses the player's most played champions" do
    seed_two_patches()

    MatchStoreMemory.put_games(
      for(_ <- 1..3, do: game(puuid: "ME", champion_name: "Ahri", team_position: "MIDDLE")) ++
        [game(puuid: "ME", champion_name: "Garen", team_position: "TOP")]
    )

    assert %Overview{
             current_patch: "16.24",
             previous_patch: "16.23",
             new_patch?: false,
             champions: [%ChampionDiff{champion: "Ahri", role: "MIDDLE"}],
             names: names
           } = PatchDiff.for_player("ME")

    assert is_map(names)
  end

  test "for_player/1 flags a new patch" do
    ingest_rows([champion_stat("Ahri", "MIDDLE", 40, 20, patch: "16.24")])
    ingest_rows([champion_stat("Ahri", "MIDDLE", 40, 20, patch: "16.23")])
    MatchStoreMemory.put_games([game(puuid: "ME", champion_name: "Ahri")])

    assert %Overview{new_patch?: true, current_games: 1} = PatchDiff.for_player("ME")
  end
end
