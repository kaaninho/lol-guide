defmodule ElixirLolCode.MetaRetention.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.MetaRetention.{Core, Run, Storage}

  doctest Core, import: true

  @now ~U[2026-12-19 12:00:00Z]

  describe "patches_to_delete/2" do
    test "keeps the newest patches, sorted numerically" do
      patches = ["16.9", "16.10", "16.8", "15.24", "16.10"]
      assert Core.patches_to_delete(patches, 2) == ["16.8", "15.24"]
      assert Core.patches_to_delete(patches, 3) == ["15.24"]
    end

    test "nothing to delete with few patches" do
      assert Core.patches_to_delete([], 2) == []
      assert Core.patches_to_delete(["16.24"], 2) == []
      assert Core.patches_to_delete(["16.23", "16.24"], 2) == []
    end

    test "always keeps at least the newest patch" do
      assert Core.patches_to_delete(["16.23", "16.24"], 0) == ["16.23"]
      assert Core.patches_to_delete(["16.23", "16.24"], -1) == ["16.23"]
    end
  end

  describe "job_cutoffs/2" do
    test "done after the configured days, skipped/failed after at least 15 days" do
      assert Core.job_cutoffs(@now, 7) == %{
               done: ~U[2026-12-12 12:00:00Z],
               skipped: ~U[2026-12-04 12:00:00Z],
               failed: ~U[2026-12-04 12:00:00Z]
             }
    end

    test "a longer retention also applies to skipped and failed jobs" do
      cutoffs = Core.job_cutoffs(@now, 30)
      assert cutoffs.done == ~U[2026-11-19 12:00:00Z]
      assert cutoffs.skipped == cutoffs.done
      assert cutoffs.failed == cutoffs.done
    end
  end

  describe "run encoding" do
    test "round-trips through a JSON-friendly map" do
      run = Core.run(@now, ["16.9", "16.10"], 812, 40)
      assert run.deleted_patches == ["16.10", "16.9"]

      encoded = Core.encode_run(run)
      assert encoded == encoded |> Jason.encode!() |> Jason.decode!()
      assert Core.decode_run(encoded) == run
    end

    test "unreadable values decode to nil or safe defaults" do
      assert Core.decode_run(nil) == nil
      assert Core.decode_run(%{}) == nil
      assert Core.decode_run(%{"at" => "gestern"}) == nil

      assert Core.decode_run(%{"at" => "2026-12-19T12:00:00Z", "deleted_jobs" => -3}) ==
               %Run{at: @now, deleted_patches: [], deleted_matches: 0, deleted_jobs: 0}
    end
  end

  test "storage/5 sorts patches, sums games and counts all queue entries" do
    store = %{
      db_bytes: 88_080_384,
      rows: %{seen_matches: 3, champion_stats: 30, matchup_stats: 20, build_stats: 200}
    }

    summary = [
      %{patch: "16.9", tier: "GOLD", games: 1},
      %{patch: "16.10", tier: "GOLD", games: 1},
      %{patch: "16.10", tier: "SILVER", games: 1}
    ]

    counts = %{players: 50, pending: 4, done: 10, skipped: 2, failed: 1}
    run = Core.run(@now, [], 0, 0)

    assert Core.storage(store, summary, counts, run, 2) == %Storage{
             db_bytes: 88_080_384,
             patches: ["16.10", "16.9"],
             games: 3,
             rows: %{
               seen_matches: 3,
               champion_stats: 30,
               matchup_stats: 20,
               build_stats: 200,
               crawl_jobs: 17
             },
             last_run: run,
             keep_patches: 2
           }
  end
end
