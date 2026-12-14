defmodule ElixirLolCode.RankHistory.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Profiles.RankedEntry
  alias ElixirLolCode.RankHistory.{Chart, Core, Snapshot}

  @t0 ~U[2026-12-01 10:00:00.000000Z]

  defp at(hours), do: DateTime.add(@t0, hours * 3600, :second)

  defp snap(tier, rank, lp, hours, opts \\ []) do
    %Snapshot{
      puuid: "ME",
      queue: Keyword.get(opts, :queue, :solo_duo),
      tier: tier,
      rank: rank,
      league_points: lp,
      wins: Keyword.get(opts, :wins, 10),
      losses: Keyword.get(opts, :losses, 10),
      recorded_at: at(hours)
    }
  end

  defp game(id, hours, win, opts \\ []) do
    %PlayerGame{
      match_id: "M#{id}",
      puuid: "ME",
      queue_id: Keyword.get(opts, :queue_id, 420),
      patch: Keyword.get(opts, :patch, "16.23"),
      started_at: DateTime.add(at(hours), -1800, :second),
      ended_at: at(hours),
      win: win,
      remake: Keyword.get(opts, :remake, false)
    }
  end

  describe "snapshot/3" do
    test "builds a snapshot from a solo/duo entry" do
      entry = %RankedEntry{
        queue: :solo_duo,
        tier: "GOLD",
        rank: "II",
        league_points: 67,
        wins: 54,
        losses: 46,
        win_rate: 54.0
      }

      assert {:ok,
              %Snapshot{
                puuid: "ME",
                queue: :solo_duo,
                tier: "GOLD",
                rank: "II",
                league_points: 67,
                wins: 54,
                losses: 46,
                recorded_at: @t0
              }} = Core.snapshot(entry, "ME", @t0)
    end

    test "drops the rank for apex tiers" do
      entry = %RankedEntry{queue: :flex, tier: "MASTER", rank: "I", league_points: 120}

      assert {:ok, %Snapshot{queue: :flex, tier: "MASTER", rank: nil}} =
               Core.snapshot(entry, "ME", @t0)
    end

    test "skips other queues, unranked and unknown tiers" do
      assert :skip =
               Core.snapshot(%RankedEntry{queue: {:other, "CHERRY"}, tier: "GOLD"}, "ME", @t0)

      assert :skip = Core.snapshot(%RankedEntry{queue: :solo_duo, tier: nil}, "ME", @t0)
      assert :skip = Core.snapshot(%RankedEntry{queue: :solo_duo, tier: "WOOD"}, "ME", @t0)
    end

    test "snapshots/3 keeps solo/duo and flex" do
      entries = [
        %RankedEntry{queue: :flex, tier: "SILVER", rank: "I", league_points: 12},
        %RankedEntry{queue: {:other, "X"}, tier: "GOLD", rank: "I"},
        %RankedEntry{queue: :solo_duo, tier: "GOLD", rank: "II", league_points: 67}
      ]

      assert [%{queue: :flex}, %{queue: :solo_duo}] = Core.snapshots(entries, "ME", @t0)
    end
  end

  describe "changed?/2" do
    test "first snapshot is always a change" do
      assert Core.changed?(nil, snap("GOLD", "II", 10, 0))
    end

    test "same tier/rank/LP/wins/losses at another time is no change" do
      refute Core.changed?(snap("GOLD", "II", 10, 0), snap("GOLD", "II", 10, 5))
    end

    test "any of tier, rank, LP, wins, losses is a change" do
      base = snap("GOLD", "II", 10, 0)
      assert Core.changed?(base, snap("SILVER", "II", 10, 1))
      assert Core.changed?(base, snap("GOLD", "I", 10, 1))
      assert Core.changed?(base, snap("GOLD", "II", 11, 1))
      assert Core.changed?(base, snap("GOLD", "II", 10, 1, wins: 11))
      assert Core.changed?(base, snap("GOLD", "II", 10, 1, losses: 11))
    end
  end

  describe "score/3" do
    test "Iron IV 0 LP is 0, each division adds 100" do
      assert Core.score("IRON", "IV", 0) == 0
      assert Core.score("IRON", "III", 0) == 100
      assert Core.score("IRON", "I", 99) == 399
      assert Core.score("BRONZE", "IV", 0) == 400
      assert Core.score("GOLD", "II", 67) == 1467
      assert Core.score("EMERALD", "IV", 0) == 2000
      assert Core.score("DIAMOND", "I", 100) == 2800
    end

    test "apex tiers share the base 2800 + LP" do
      assert Core.master_base() == 2800
      assert Core.score("MASTER", nil, 0) == 2800
      assert Core.score("GRANDMASTER", nil, 350) == 3150
      assert Core.score("CHALLENGER", "I", 1200) == 4000
    end

    test "unknown tier or division" do
      assert Core.score("WOOD", "I", 0) == nil
      assert Core.score("GOLD", "V", 0) == nil
      assert Core.score(snap("GOLD", "II", 67, 0)) == 1467
    end
  end

  describe "tick/1 and ticks/2" do
    test "tick labels divisions and marks tier boundaries" do
      assert %{tier: "GOLD", rank: "IV", lp: 0, major: true} = Core.tick(1200)
      assert %{tier: "GOLD", rank: "II", lp: 0, major: false} = Core.tick(1400)
      assert %{tier: "MASTER", rank: nil, lp: 0, major: true} = Core.tick(2800)
      assert %{tier: "MASTER", lp: 300, major: false} = Core.tick(3100)
    end

    test "small ranges get every division" do
      assert Enum.map(Core.ticks(1300, 1600), & &1.score) == [1300, 1400, 1500, 1600]
    end

    test "large ranges keep only tier boundaries and every 500 above master" do
      scores = Core.ticks(800, 3900) |> Enum.map(& &1.score)
      assert scores == [800, 1200, 1600, 2000, 2400, 2800, 3300, 3800]
    end
  end

  describe "y_range/1" do
    test "pads and rounds to full hundreds" do
      assert Core.y_range([1467, 1510]) == {1400, 1600}
      assert Core.y_range([1400]) == {1300, 1500}
      assert Core.y_range([10]) == {0, 100}
    end
  end

  describe "chart/3" do
    test "empty without snapshots" do
      assert %Chart{queue: :flex, points: [], enough_data?: false} = Core.chart([], [], :flex)
    end

    test "a single point is not enough data" do
      chart = Core.chart([snap("GOLD", "II", 67, 0)], [], :solo_duo)
      refute chart.enough_data?
      assert chart.current.league_points == 67
      assert chart.delta_lp == 0
    end

    test "sorted points on the continuous scale, delta across a promotion" do
      snapshots = [
        snap("GOLD", "I", 10, 2),
        snap("GOLD", "II", 80, 0),
        snap("SILVER", "I", 0, 1, queue: :flex),
        snap("GOLD", "I", 95, 1)
      ]

      chart = Core.chart(snapshots, [], :solo_duo)

      assert chart.enough_data?
      assert Enum.map(chart.points, & &1.score) == [1480, 1595, 1510]
      assert chart.x_min == at(0) and chart.x_max == at(2)
      assert chart.delta_lp == 30
      assert %Snapshot{tier: "GOLD", rank: "I", league_points: 10} = chart.current
      assert %Snapshot{rank: "II"} = chart.first
      assert {chart.y_min, chart.y_max} == {1400, 1700}
      assert Enum.map(chart.ticks, & &1.score) == [1400, 1500, 1600, 1700]
    end

    test "patch and streak markers inside the period, streaks only for solo/duo" do
      snapshots = [snap("GOLD", "II", 0, 0), snap("GOLD", "II", 50, 20)]

      games = [
        # vor dem Zeitraum: zählt weder als Serie noch als Patchwechsel-Marker
        game(0, -2, true),
        game(1, 1, true),
        game(2, 2, true),
        game(3, 3, true, patch: "16.24"),
        game(4, 4, false, patch: "16.24", remake: true),
        game(5, 5, false, patch: "16.24"),
        game(6, 6, false, patch: "16.24"),
        game(7, 7, false, patch: "16.24"),
        game(8, 8, false, patch: "16.24"),
        game(9, 9, true, patch: "16.24", queue_id: 440)
      ]

      chart = Core.chart(snapshots, games, :solo_duo)

      # nach Zeit sortiert: Patch (Start von Spiel 3) vor dem Ende der Siegesserie
      assert [
               %{kind: :patch, patch: "16.24", at: patch_at},
               %{kind: :win_streak, count: 3, at: win_end},
               %{kind: :loss_streak, count: 4, at: loss_end, from: loss_from}
             ] = chart.markers

      assert win_end == at(3)
      assert patch_at == DateTime.add(at(3), -1800, :second)
      assert loss_end == at(8)
      assert loss_from == DateTime.add(at(5), -1800, :second)

      flex = Core.chart(Enum.map(snapshots, &%{&1 | queue: :flex}), games, :flex)
      assert [%{kind: :patch}] = flex.markers
    end
  end

  describe "streak_markers/4" do
    test "requires the minimum length" do
      games = [game(1, 1, true), game(2, 2, true), game(3, 3, false)]
      assert Core.streak_markers(games, at(0), at(10)) == []
      assert [%{kind: :win_streak, count: 2}] = Core.streak_markers(games, at(0), at(10), 2)
    end
  end

  describe "patch_markers/3" do
    test "ignores games without patch and changes outside the period" do
      games = [
        game(1, 1, true, patch: "16.22"),
        game(2, 2, true, patch: nil),
        game(3, 3, true, patch: "16.23"),
        game(4, 30, true, patch: "16.24")
      ]

      assert [%{patch: "16.23"}] = Core.patch_markers(games, at(0), at(10))
    end
  end
end
