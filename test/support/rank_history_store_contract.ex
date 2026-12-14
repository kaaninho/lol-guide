defmodule ElixirLolCode.RankHistoryStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.RankHistoryStore`-Adapter.

      use ElixirLolCode.RankHistoryStoreContract, store: ElixirLolCode.Adapters.RankHistoryStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig
  (Ecto-Sandbox bzw. `RankHistoryStoreMemory.reset/0` im `setup`).
  """

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      alias ElixirLolCode.RankHistory.Snapshot

      @store unquote(store)
      @t0 ~U[2026-12-01 10:00:00.000000Z]

      defp snap(hours, attrs \\ []) do
        struct!(
          %Snapshot{
            puuid: "PUUID-ME",
            queue: :solo_duo,
            tier: "GOLD",
            rank: "II",
            league_points: 10 + hours,
            wins: 20,
            losses: 18,
            recorded_at: DateTime.add(@t0, hours * 3600, :second)
          },
          attrs
        )
      end

      describe "RankHistoryStore contract (#{inspect(unquote(store))})" do
        test "latest_snapshot is nil without snapshots" do
          assert @store.latest_snapshot("PUUID-ME", :solo_duo) == nil
          assert @store.snapshots("PUUID-ME", :solo_duo, []) == []
        end

        test "records and returns snapshots unchanged" do
          snapshot = snap(0, tier: "MASTER", rank: nil, league_points: 120)
          assert :ok = @store.record_snapshot(snapshot)
          assert @store.latest_snapshot("PUUID-ME", :solo_duo) == snapshot
          assert @store.snapshots("PUUID-ME", :solo_duo, []) == [snapshot]
        end

        test "latest_snapshot is the newest by recorded_at, per puuid and queue" do
          for s <- [snap(2), snap(0), snap(5, queue: :flex), snap(9, puuid: "PUUID-OTHER")] do
            assert :ok = @store.record_snapshot(s)
          end

          assert @store.latest_snapshot("PUUID-ME", :solo_duo) == snap(2)
          assert @store.latest_snapshot("PUUID-ME", :flex) == snap(5, queue: :flex)
          assert @store.latest_snapshot("PUUID-OTHER", :solo_duo) == snap(9, puuid: "PUUID-OTHER")
        end

        test "snapshots are ascending, filtered by queue, since and limit" do
          for s <- [snap(3), snap(1), snap(2, queue: :flex), snap(0), snap(4)] do
            assert :ok = @store.record_snapshot(s)
          end

          assert @store.snapshots("PUUID-ME", :solo_duo, []) == [
                   snap(0),
                   snap(1),
                   snap(3),
                   snap(4)
                 ]

          assert @store.snapshots("PUUID-ME", :flex, []) == [snap(2, queue: :flex)]

          since = DateTime.add(@t0, 3600, :second)

          assert @store.snapshots("PUUID-ME", :solo_duo, since: since) == [
                   snap(1),
                   snap(3),
                   snap(4)
                 ]

          assert @store.snapshots("PUUID-ME", :solo_duo, limit: 2) == [snap(3), snap(4)]
          assert @store.snapshots("PUUID-ME", :solo_duo, since: since, limit: 1) == [snap(4)]
        end

        test "does not deduplicate (the core decides)" do
          assert :ok = @store.record_snapshot(snap(1))
          assert :ok = @store.record_snapshot(snap(1))
          assert length(@store.snapshots("PUUID-ME", :solo_duo, [])) == 2
        end
      end
    end
  end
end
