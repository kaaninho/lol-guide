defmodule ElixirLolCode.CrawlStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.CrawlStore`-Adapter.

      use ElixirLolCode.CrawlStoreContract, store: ElixirLolCode.Adapters.CrawlStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig.
  """

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      alias ElixirLolCode.MetaCrawl.{MatchJob, Player}

      @crawl_store unquote(store)

      defp crawl_player(puuid, attrs \\ []) do
        struct!(%Player{puuid: puuid, platform: "euw1", tier: "SILVER", division: "II"}, attrs)
      end

      defp crawl_job(match_id, attrs \\ []) do
        struct!(
          %MatchJob{match_id: match_id, region: "europe", tier: "GOLD", source_puuid: "P1"},
          attrs
        )
      end

      describe "contract: crawl store" do
        test "players round-trip and upsert only refreshes tier and division" do
          at = ~U[2026-12-19 10:00:00.000000Z]

          player =
            crawl_player("P1",
              main_role: "MIDDLE",
              priority: 80,
              next_crawl_at: at,
              last_crawled_at: at
            )

          :ok = @crawl_store.upsert_players([player])
          assert @crawl_store.get_player("P1") == player

          :ok = @crawl_store.upsert_players([crawl_player("P1", tier: "GOLD", division: "IV")])

          assert @crawl_store.get_player("P1") ==
                   %{player | tier: "GOLD", division: "IV"}

          :ok = @crawl_store.update_player(%{player | priority: 10, main_role: nil})
          assert %Player{priority: 10, main_role: nil} = @crawl_store.get_player("P1")
          assert @crawl_store.get_player("NOPE") == nil
        end

        test "due_players/2 orders by priority, then due time (nil first)" do
          now = ~U[2026-12-19 12:00:00.000000Z]

          :ok =
            @crawl_store.upsert_players([
              crawl_player("LOW", priority: 10),
              crawl_player("HIGH_LATE",
                priority: 90,
                next_crawl_at: ~U[2026-12-19 11:00:00.000000Z]
              ),
              crawl_player("HIGH_NEW", priority: 90),
              crawl_player("FUTURE",
                priority: 100,
                next_crawl_at: ~U[2026-12-19 13:00:00.000000Z]
              )
            ])

          assert Enum.map(@crawl_store.due_players(now, 10), & &1.puuid) == [
                   "HIGH_NEW",
                   "HIGH_LATE",
                   "LOW"
                 ]

          assert Enum.map(@crawl_store.due_players(now, 1), & &1.puuid) == ["HIGH_NEW"]
        end

        test "due_players_in/3 only returns due players within the priority range" do
          now = ~U[2026-12-19 12:00:00.000000Z]

          :ok =
            @crawl_store.upsert_players([
              crawl_player("T1", priority: 90),
              crawl_player("T2", priority: 60),
              crawl_player("B1", priority: 59),
              crawl_player("B2", priority: 10),
              crawl_player("LATER",
                priority: 50,
                next_crawl_at: ~U[2026-12-19 13:00:00.000000Z]
              )
            ])

          assert Enum.map(@crawl_store.due_players_in(now, 60..100, 10), & &1.puuid) == [
                   "T1",
                   "T2"
                 ]

          assert Enum.map(@crawl_store.due_players_in(now, 0..59, 10), & &1.puuid) == [
                   "B1",
                   "B2"
                 ]

          assert Enum.map(@crawl_store.due_players_in(now, 0..59, 1), & &1.puuid) == ["B1"]
        end

        test "enqueue_matches/1 ignores known ids and next_matches/1 orders by priority, then insertion" do
          assert @crawl_store.enqueue_matches([
                   crawl_job("M1", priority: 50),
                   crawl_job("M2", priority: 80)
                 ]) == 2

          assert @crawl_store.enqueue_matches([
                   crawl_job("M3", priority: 50),
                   crawl_job("M1", priority: 99)
                 ]) == 1

          assert [
                   %MatchJob{
                     match_id: "M2",
                     status: :pending,
                     attempts: 0,
                     region: "europe",
                     tier: "GOLD",
                     source_puuid: "P1"
                   }
                   | _
                 ] =
                   @crawl_store.next_matches(10)

          assert Enum.map(@crawl_store.next_matches(10), & &1.match_id) == ["M2", "M1", "M3"]
          assert Enum.map(@crawl_store.next_matches(2), & &1.match_id) == ["M2", "M1"]
        end

        test "done_since/1 counts matches finished as done since the given time" do
          before = DateTime.add(DateTime.utc_now(), -1, :second)

          assert @crawl_store.enqueue_matches([
                   crawl_job("D1"),
                   crawl_job("D2"),
                   crawl_job("S1"),
                   crawl_job("P1")
                 ]) == 4

          :ok = @crawl_store.finish_match("D1", :done)
          :ok = @crawl_store.finish_match("D2", :done)
          :ok = @crawl_store.finish_match("S1", :skipped)

          assert @crawl_store.done_since(before) == 2
          assert @crawl_store.done_since(DateTime.add(DateTime.utc_now(), 60, :second)) == 0
        end

        test "finish_match/2 sets the status; failures retry up to 3 attempts" do
          2 = @crawl_store.enqueue_matches([crawl_job("M1"), crawl_job("M2")])

          :ok = @crawl_store.finish_match("M1", :done)
          :ok = @crawl_store.finish_match("M2", :failed)

          assert [%MatchJob{match_id: "M2", attempts: 1, status: :pending}] =
                   @crawl_store.next_matches(10)

          :ok = @crawl_store.finish_match("M2", :failed)
          :ok = @crawl_store.finish_match("M2", :failed)
          assert @crawl_store.next_matches(10) == []

          assert @crawl_store.enqueue_matches([crawl_job("M1")]) == 0
          :ok = @crawl_store.finish_match("UNKNOWN", :done)
        end

        test "counts/0" do
          :ok = @crawl_store.upsert_players([crawl_player("P1"), crawl_player("P2")])
          4 = @crawl_store.enqueue_matches(Enum.map(1..4, &crawl_job("M#{&1}")))
          :ok = @crawl_store.finish_match("M1", :done)
          :ok = @crawl_store.finish_match("M2", :skipped)
          for _ <- 1..3, do: @crawl_store.finish_match("M3", :failed)

          assert @crawl_store.counts() == %{
                   players: 2,
                   pending: 1,
                   done: 1,
                   skipped: 1,
                   failed: 1
                 }
        end

        test "prune_finished/1 deletes finished jobs older than the cutoff per status" do
          4 =
            @crawl_store.enqueue_matches([
              crawl_job("DONE"),
              crawl_job("SKIPPED"),
              crawl_job("FAILED"),
              crawl_job("PENDING")
            ])

          :ok = @crawl_store.finish_match("DONE", :done)
          :ok = @crawl_store.finish_match("SKIPPED", :skipped)
          for _ <- 1..3, do: :ok = @crawl_store.finish_match("FAILED", :failed)

          past = DateTime.add(DateTime.utc_now(), -1, :day)
          future = DateTime.add(DateTime.utc_now(), 1, :day)

          # Stichtag in der Vergangenheit → nichts ist alt genug
          assert @crawl_store.prune_finished(%{done: past, skipped: past, failed: past}) == 0
          assert @crawl_store.prune_finished(%{}) == 0

          # nur die genannten Status, offene nie
          assert @crawl_store.prune_finished(%{done: future, failed: future}) == 2

          assert %{pending: 1, done: 0, skipped: 1, failed: 0} = @crawl_store.counts()
          assert [%MatchJob{match_id: "PENDING"}] = @crawl_store.next_matches(10)

          # gelöschte IDs lassen sich wieder einreihen, vorhandene nicht
          assert @crawl_store.enqueue_matches([crawl_job("DONE"), crawl_job("SKIPPED")]) == 1
        end

        test "get_state/1 and put_state/2" do
          assert @crawl_store.get_state("runner") == nil
          :ok = @crawl_store.put_state("runner", %{"paused" => true})
          :ok = @crawl_store.put_state("ladder", %{"tier" => "GOLD", "page" => 3})
          :ok = @crawl_store.put_state("runner", %{"paused" => false})

          assert @crawl_store.get_state("runner") == %{"paused" => false}
          assert @crawl_store.get_state("ladder") == %{"tier" => "GOLD", "page" => 3}
        end
      end
    end
  end
end
