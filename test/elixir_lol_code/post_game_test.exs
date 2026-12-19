defmodule ElixirLolCode.PostGameTest do
  # Globale Memory-Stores und Caches → nicht async.
  use ExUnit.Case, async: false

  import ElixirLolCode.LaneDetailsFixtures

  import ElixirLolCode.MetaFixtures,
    only: [fill_summary: 1, ingest_rows: 1, matchup_stat: 6, build_stat: 6]

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    LaneStoreMemory,
    MatchStoreMemory,
    MetaStoreMemory
  }

  alias ElixirLolCode.{Meta, PostGame, StaticData}
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.PostGame.Review

  @puuid "PUUID-ME"

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    LaneStoreMemory.reset()
    MetaStoreMemory.reset()
    Meta.clear_cache()
    StaticData.clear_cache()
    on_exit(fn -> Meta.clear_cache() end)
  end

  defp lane_timeline do
    timeline(
      frames:
        for m <- 0..16 do
          frame(m * 60_000, me: [cs: m * 6, gold: 500 + m * 400], opp: [cs: m * 7])
        end
    )
  end

  # Neuestes Spiel (Ahri gegen Zed mit Timeline) + 5 ältere Spiele.
  defp store_history do
    newest =
      lane_player_game(
        gold_diff_at_10: -300,
        gold_diff_at_15: -500,
        cs_diff_at_10: -10,
        cs_diff_at_15: -15,
        xp_diff_at_10: 0,
        xp_diff_at_15: 0,
        deaths_before_15: 2,
        kills: 2,
        deaths: 5,
        assists: 3,
        win: false
      )

    :ok = MatchStoreMemory.store_match(newest.match_id, %{}, lane_timeline(), [newest])

    older =
      for i <- 1..5 do
        lane_player_game(
          match_id: "EUW1_OLD_#{i}",
          ended_at: DateTime.add(newest.ended_at, -i * 3600, :second),
          cs_diff_at_10: 2,
          deaths_before_15: 1
        )
      end

    MatchStoreMemory.put_games(older)
    newest
  end

  test "latest_review/1 compares with the meta matchup and the own history" do
    newest = store_history()

    fill_summary(30)

    ingest_rows([
      matchup_stat("Ahri", "MIDDLE", "Zed", 100, 50,
        timeline_games_10: 100,
        timeline_games_15: 100,
        cs_diff_10: 400,
        gold_diff_10: 10_000
      ),
      build_stat("Ahri", "MIDDLE", :core, "6655-4645-3089", 230, 129)
    ])

    :ok =
      BuildStoreMemory.store_builds([
        %PlayerBuild{
          match_id: newest.match_id,
          puuid: @puuid,
          champion_name: "Ahri",
          team_position: "MIDDLE",
          patch: "16.24",
          item_purchases: [6655, 3157, 3089],
          keystone: 8112
        }
      ])

    assert {:ok, %Review{match_id: "EUW1_LANE", status: :ok} = review} =
             PostGame.latest_review(@puuid)

    cs = Enum.find(review.comparisons, &(&1.key == :cs_diff_10))
    assert cs.basis.kind == :meta_matchup
    assert cs.reference == 4.0
    assert cs.verdict == :bad

    deaths = Enum.find(review.comparisons, &(&1.key == :deaths_before_15))
    assert deaths.basis.kind == :own_champion
    assert deaths.basis.games == 5

    assert %{matches?: false, meta: [6655, 4645, 3089]} = review.build.core
    assert review.build.core.own_label =~ "Ludens Begleiter"

    assert length(review.hints) == 3
    assert hd(review.hints).key == :cs_diff_10
  end

  test "review/2 derives the lane phase of the game from the stored timeline" do
    newest = store_history()

    assert {:ok, review} = PostGame.review(@puuid, newest.match_id)
    # Ohne Lane-Historie im LaneStore keine CS-Zeile, aber die Lane-Phase ist abgeleitet.
    assert review.status == :ok
    assert Enum.any?(review.comparisons, &(&1.key == :cs_diff_10))
    refute review.thin?
  end

  test "errors without games or for unknown matches" do
    assert PostGame.latest_review(@puuid) == {:error, :no_games}
    store_history()
    assert PostGame.review(@puuid, "EUW1_NOPE") == {:error, :not_found}
  end

  test "find_player/2 only finds tracked players (no Riot request)" do
    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: @puuid,
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1"
      })

    assert {:ok, %TrackedPlayer{puuid: @puuid}} = PostGame.find_player("faker fan#euw", "euw1")
    assert PostGame.find_player("Someone#EUW", "euw1") == {:error, :not_tracked}
    assert PostGame.find_player("broken", "euw1") == {:error, :invalid_riot_id}
  end
end
