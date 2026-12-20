defmodule ElixirLolCodeWeb.GameReviewLiveTest do
  # Globale Memory-Stores, Caches und PubSub-Themen → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsFactory

  import ElixirLolCode.MetaFixtures,
    only: [fill_summary: 1, ingest_rows: 1, matchup_stat: 6, build_stat: 6]

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    LaneStoreMemory,
    MatchStoreMemory,
    MetaStoreMemory
  }

  alias ElixirLolCode.{Meta, StaticData}
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Sync.Status, as: SyncStatus

  @puuid "PUUID-ME"
  @path "/summoners/euw1/Faker Fan-EUW/games/"

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    LaneStoreMemory.reset()
    ElixirLolCode.Adapters.GoalsStoreMemory.reset()
    MetaStoreMemory.reset()
    Meta.clear_cache()
    StaticData.clear_cache()
    on_exit(fn -> Meta.clear_cache() end)

    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: @puuid,
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1"
      })

    :ok
  end

  defp store_game(attrs) do
    game =
      game(
        Keyword.merge(
          [
            match_id: "EUW1_REVIEW",
            puuid: @puuid,
            patch: "16.24",
            win: false,
            opponent_champion_name: "Zed",
            gold_diff_at_10: 900,
            cs_diff_at_10: -8,
            ended_at: ~U[2026-12-18 21:00:00Z]
          ],
          attrs
        )
      )

    MatchStoreMemory.put_games([game])
    game
  end

  test "full review: rows with source, hints, build vs. meta and nav marks games", %{conn: conn} do
    store_game([])
    fill_summary(30)

    ingest_rows([
      matchup_stat("Ahri", "MIDDLE", "Zed", 100, 50,
        timeline_games_10: 100,
        cs_diff_10: 400,
        gold_diff_10: 15_000
      ),
      build_stat("Ahri", "MIDDLE", :core, "6655-4645-3089", 230, 129)
    ])

    :ok =
      BuildStoreMemory.store_builds([
        %PlayerBuild{
          match_id: "EUW1_REVIEW",
          puuid: @puuid,
          champion_name: "Ahri",
          item_purchases: [6655, 3157, 3089],
          keystone: 8112
        }
      ])

    {:ok, view, _html} = live(conn, @path <> "EUW1_REVIEW")
    render_async(view, 2_000)

    assert has_element?(view, "#game-review", "Niederlage")
    assert has_element?(view, "#game-review", "vs. Zed")

    assert has_element?(
             view,
             "#review-rows-cs_diff_10[data-verdict=bad]",
             "Meta Silber/Gold · Patch 16.24 · 100 Spiele"
           )

    assert has_element?(view, "#review-rows-gold_diff_10[data-verdict=good]")
    assert has_element?(view, "#review-hints li[data-kind=improve]", "CS-Vorsprung bei 10 Min.")

    assert has_element?(
             view,
             "#review-hints li[data-kind=build]",
             "weicht vom häufigsten Meta-Kern"
           )

    assert has_element?(view, "#review-build-core[data-matches=false]", "Zhonyas Stundenglas")
    assert has_element?(view, "#review-build-core", "56 % Winrate · 230 Spiele")

    assert has_element?(
             view,
             ~s|#nav-games[aria-current="page"][href="/summoners/euw1/Faker%20Fan-EUW"]|
           )

    refute has_element?(view, ~s|#nav-overview[aria-current]|)
  end

  test "thin data and remakes are reported honestly", %{conn: conn} do
    store_game(match_id: "EUW1_THIN")
    store_game(match_id: "EUW1_REMAKE", remake: true)

    {:ok, view, _html} = live(conn, @path <> "EUW1_THIN")
    render_async(view, 2_000)
    assert has_element?(view, "#review-note", "Zu wenige Vergleichsdaten")
    assert has_element?(view, "#review-hints", "keine Hinweise")

    {:ok, view, _html} = live(conn, @path <> "EUW1_REMAKE")
    render_async(view, 2_000)
    assert has_element?(view, "#review-note[data-status=remake]", "Remake")
    refute has_element?(view, "#review-rows")
  end

  test "unknown match: hint, then loads after the next sync", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path <> "EUW1_LATER")
    render_async(view, 2_000)
    assert has_element?(view, "#game-review-error", "Spiel nicht gefunden")

    store_game(match_id: "EUW1_LATER")

    Phoenix.PubSub.broadcast(
      ElixirLolCode.PubSub,
      "sync:" <> @puuid,
      {:sync_status, %SyncStatus{puuid: @puuid, state: :idle}}
    )

    render(view)
    render_async(view, 2_000)
    refute has_element?(view, "#game-review-error")
    assert has_element?(view, "#game-review", "vs. Zed")
  end

  test "players that are not tracked are not looked up at Riot", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Someone-EUW/games/EUW1_X")
    assert has_element?(view, "#game-review-error", "Spieler nicht gespeichert")
  end

  test "section „Deine Ziele“ checks the game against active goals", %{conn: conn} do
    store_game(deaths: 3, cs: 150, kill_participation: nil)
    store = ElixirLolCode.Adapters.GoalsStoreMemory

    goal = fn attrs ->
      struct!(%ElixirLolCode.Goals.Goal{puuid: @puuid, kind: :deaths, target: 4}, attrs)
    end

    {:ok, met} = store.create_goal(goal.(created_at: ~U[2026-12-01 00:00:00Z]))

    {:ok, missed} =
      store.create_goal(goal.(kind: :cs_per_min, target: 7, created_at: ~U[2026-12-01 00:00:00Z]))

    {:ok, unmeasurable} =
      store.create_goal(
        goal.(kind: :kill_participation, target: 50, created_at: ~U[2026-12-01 00:00:00Z])
      )

    {:ok, other} =
      store.create_goal(goal.(champion_name: "Zed", created_at: ~U[2026-12-01 00:00:00Z]))

    {:ok, view, _html} = live(conn, @path <> "EUW1_REVIEW")
    render_async(view)

    assert has_element?(view, "#review-goal-#{met.id}[data-status=met]", "Tode ≤ 4")
    assert has_element?(view, "#review-goal-#{met.id}", "3")
    assert has_element?(view, "#review-goal-#{missed.id}[data-status=missed]", "5")
    assert has_element?(view, "#review-goal-#{unmeasurable.id}", "nicht messbar")
    assert has_element?(view, ~s|#review-goals a[href="/summoners/euw1/Faker%20Fan-EUW/goals"]|)
    refute has_element?(view, "#review-goal-#{other.id}")
  end

  describe "pick feedback line" do
    alias ElixirLolCode.Adapters.PickSnapshotStoreMemory
    alias ElixirLolCode.PickFeedback.Snapshot

    setup do
      PickSnapshotStoreMemory.reset()
      on_exit(&PickSnapshotStoreMemory.reset/0)
    end

    defp put_snapshot(attrs) do
      {:ok, _} =
        PickSnapshotStoreMemory.put_snapshot(
          struct!(
            %Snapshot{
              puuid: @puuid,
              champion: "Ahri",
              opponent: "Zed",
              suggestions: [
                %{champion: "Ahri", score: 56.0, kind: :pool},
                %{champion: "Lux", score: 53.0, kind: :pool}
              ],
              rank: 1,
              score: 56.0,
              kind: :pool
            },
            attrs
          )
        )
    end

    test "followed the picker", %{conn: conn} do
      game = store_game([])
      put_snapshot(locked_at: DateTime.add(game.started_at, -180))

      {:ok, view, _html} = live(conn, @path <> "EUW1_REVIEW")
      render_async(view, 2_000)
      render_async(view, 2_000)

      assert has_element?(
               view,
               ~s|#review-pick-feedback[data-followed="true"]|,
               "Du bist dem Picker gefolgt (Rang 1, Score 56 %)"
             )
    end

    test "own pick outside the suggestions, with the ban", %{conn: conn} do
      game = store_game([])

      put_snapshot(
        locked_at: DateTime.add(game.started_at, -180),
        suggestions: [%{champion: "Lux", score: 53.0, kind: :pool}],
        rank: nil,
        score: nil,
        kind: nil,
        ban: "Yasuo",
        ban_suggestions: ["Zed", "Yasuo"],
        ban_rank: 2
      )

      {:ok, view, _html} = live(conn, @path <> "EUW1_REVIEW")
      render_async(view, 2_000)
      render_async(view, 2_000)

      assert has_element?(
               view,
               ~s|#review-pick-feedback[data-followed="false"]|,
               "Eigener Pick, nicht empfohlen"
             )

      assert has_element?(view, "#review-pick-feedback-ban", "Bann: Yasuo – empfohlen (Rang 2)")
    end

    test "no line without a snapshot", %{conn: conn} do
      store_game([])
      {:ok, view, _html} = live(conn, @path <> "EUW1_REVIEW")
      render_async(view, 2_000)
      render_async(view, 2_000)
      assert has_element?(view, "#review-rows")
      refute has_element?(view, "#review-pick-feedback")
    end
  end
end
