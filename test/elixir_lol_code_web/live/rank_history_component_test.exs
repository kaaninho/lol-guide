defmodule ElixirLolCodeWeb.RankHistoryComponentTest do
  # Profilseite + globale Memory-Adapter → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.SyncTestHelpers

  alias ElixirLolCode.Adapters.{MatchStoreMemory, RankHistoryStoreMemory}
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.RankHistory.{Core, Snapshot}
  alias ElixirLolCodeWeb.RankHistoryComponents

  @puuid "PUUID-ME"
  @path "/summoners/euw1/Faker Fan-EUW"

  setup do
    reset_sync!()
    RankHistoryStoreMemory.reset()

    on_exit(fn ->
      reset_sync!()
      RankHistoryStoreMemory.reset()
    end)

    :ok
  end

  defp ago(hours), do: DateTime.add(DateTime.utc_now(), round(-hours * 3600), :second)

  defp seed_solo(hours_ago, lp) do
    :ok =
      RankHistoryStoreMemory.record_snapshot(%Snapshot{
        puuid: @puuid,
        queue: :solo_duo,
        tier: "GOLD",
        rank: "II",
        league_points: lp,
        wins: 50,
        losses: 46,
        recorded_at: ago(hours_ago)
      })
  end

  defp game(id, hours_ago, win, patch) do
    %PlayerGame{
      match_id: "RH#{id}",
      puuid: @puuid,
      queue_id: 420,
      patch: patch,
      started_at: ago(hours_ago + 0.5),
      ended_at: ago(hours_ago),
      win: win
    }
  end

  describe "on the profile page" do
    test "first visit shows the empty state", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      html = render_async(view)

      assert html =~ "Rangverlauf"
      assert has_element?(view, "#rank-history-empty", "Verlauf wird ab jetzt aufgezeichnet")
      refute has_element?(view, "#rank-history-chart")
      # die aktuelle Aufnahme wurde gespeichert
      assert [%Snapshot{league_points: 67}] =
               RankHistoryStoreMemory.snapshots(@puuid, :solo_duo, [])
    end

    test "renders the chart with axis, markers and delta", %{conn: conn} do
      seed_solo(48, 20)

      MatchStoreMemory.put_games([
        game(1, 40, true, "16.23"),
        game(2, 30, true, "16.24"),
        game(3, 20, true, "16.24"),
        game(4, 10, true, "16.24")
      ])

      {:ok, view, _html} = live(conn, @path)
      render_async(view)

      assert has_element?(view, "#rank-history-chart")
      assert has_element?(view, "#rank-history-summary", "Gold II · 67 LP")
      assert has_element?(view, "#rank-history-summary", "+47 LP seit")
      assert has_element?(view, "#rank-history-chart text", "Gold II")
      assert has_element?(view, "#rank-history-chart .rank-marker-patch title", "Patch 16.24")

      assert has_element?(
               view,
               "#rank-history-chart .rank-marker-win_streak title",
               "4 Siege in Folge"
             )

      assert has_element?(view, "#rank-history-chart .rank-point title", "Gold II · 20 LP")
    end

    test "switches between Solo/Duo and Flex", %{conn: conn} do
      seed_solo(5, 20)

      {:ok, view, _html} = live(conn, @path)
      render_async(view)

      assert has_element?(view, "#rank-history-solo_duo[aria-selected=true]")
      assert has_element?(view, "#rank-history-chart")

      view |> element("#rank-history-flex") |> render_click()

      assert has_element?(view, "#rank-history-flex[aria-selected=true]")
      assert has_element?(view, "#rank-history-summary", "Silver I · 12 LP")
      assert has_element?(view, "#rank-history-empty")
      refute has_element?(view, "#rank-history-chart")

      view |> element("#rank-history-solo_duo") |> render_click()
      assert has_element?(view, "#rank-history-chart")
    end

    test "reloads after a finished sync run and keeps the selected queue", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_async(view)
      view |> element("#rank-history-flex") |> render_click()
      assert has_element?(view, "#rank-history-empty")

      :ok =
        RankHistoryStoreMemory.record_snapshot(%Snapshot{
          puuid: @puuid,
          queue: :flex,
          tier: "SILVER",
          rank: "I",
          league_points: 40,
          wins: 11,
          losses: 9,
          recorded_at: DateTime.add(DateTime.utc_now(), 60, :second)
        })

      send(view.pid, {:sync_status, %{ElixirLolCode.Sync.status(@puuid) | state: :idle}})

      assert has_element?(view, "#rank-history-flex[aria-selected=true]")
      assert has_element?(view, "#rank-history-chart")
      assert has_element?(view, "#rank-history-summary", "Silver I · 40 LP")
      assert has_element?(view, "#rank-history-summary", "+28 LP seit")
    end
  end

  describe "labels" do
    test "axis ticks and ranks" do
      assert RankHistoryComponents.tick_label(Core.tick(1200)) == "Gold IV"
      assert RankHistoryComponents.tick_label(Core.tick(2800)) == "Master"
      assert RankHistoryComponents.tick_label(Core.tick(3300)) == "Master +500"

      snapshot = %Snapshot{
        puuid: "X",
        queue: :solo_duo,
        tier: "GRANDMASTER",
        rank: nil,
        league_points: 350,
        recorded_at: ~U[2026-12-01 10:00:00Z]
      }

      assert RankHistoryComponents.rank_label(snapshot) == "Grandmaster · 350 LP"
    end
  end
end
