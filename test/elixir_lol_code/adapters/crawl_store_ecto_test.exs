defmodule ElixirLolCode.Adapters.CrawlStoreEctoTest do
  use ElixirLolCode.DataCase, async: false
  use ElixirLolCode.CrawlStoreContract, store: ElixirLolCode.Adapters.CrawlStoreEcto

  alias ElixirLolCode.Adapters.CrawlStoreEcto
  alias ElixirLolCode.MetaCrawl.MatchJob

  test "enqueues many matches in one call and counts only new ones" do
    jobs = for n <- 1..2_500, do: %MatchJob{match_id: "EUW1_#{n}", region: "europe", tier: "GOLD"}
    assert CrawlStoreEcto.enqueue_matches(jobs) == 2_500
    assert CrawlStoreEcto.enqueue_matches(Enum.take(jobs, 10)) == 0
    assert CrawlStoreEcto.counts().pending == 2_500
  end

  test "due_players/2 accepts timestamps without microsecond precision" do
    :ok =
      CrawlStoreEcto.upsert_players([
        crawl_player("P1", next_crawl_at: ~U[2026-12-19 11:59:59Z])
      ])

    assert [%{puuid: "P1"}] = CrawlStoreEcto.due_players(~U[2026-12-19 12:00:00Z], 5)
    assert [] = CrawlStoreEcto.due_players(~U[2026-12-19 11:00:00Z], 5)
  end

  test "state values survive as JSON with nested values" do
    :ok =
      CrawlStoreEcto.put_state("ladder", %{"cursor" => %{"tier" => "GOLD", "pages" => [1, 2]}})

    assert CrawlStoreEcto.get_state("ladder") == %{
             "cursor" => %{"tier" => "GOLD", "pages" => [1, 2]}
           }
  end
end
