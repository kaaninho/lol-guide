defmodule ElixirLolCode.Sync.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Sync.{Core, Run, Status}

  @now ~U[2026-12-14 12:00:00Z]

  defp tracked(attrs \\ []),
    do: struct!(%TrackedPlayer{puuid: "P", platform: "euw1"}, attrs)

  defp ids(range), do: Enum.map(range, &"EUW1_#{&1}")

  describe "new_run/3" do
    test "incremental starts at the newest match with default limit 100" do
      assert %Run{mode: :incremental, start: 0, limit: 100, page_size: 100} =
               Core.new_run(:incremental, tracked())
    end

    test "page size is capped at 100" do
      assert %Run{page_size: 100} = Core.new_run(:incremental, tracked(), page_size: 500)
      assert %Run{page_size: 20} = Core.new_run(:incremental, tracked(), page_size: 20)
    end

    test "backfill resumes at backfilled_count up to the target" do
      assert %Run{mode: :backfill, start: 300, limit: 1000} =
               Core.new_run(:backfill, tracked(backfilled_count: 300))
    end

    test "a finished or inconsistent backfill starts over (stored ids are skipped cheaply)" do
      assert %Run{start: 0} =
               Core.new_run(:backfill, tracked(backfilled_count: 400, backfill_done: true))

      assert %Run{start: 0} =
               Core.new_run(:backfill, tracked(backfilled_count: 1200, backfill_target: 1000))
    end
  end

  describe "page_opts/1" do
    test "only requests Solo/Duo pages of at most 100 ids" do
      run = Core.new_run(:backfill, tracked())
      assert Core.page_opts(run) == %{start: 0, count: 100, queue: 420, start_time: nil}
    end

    test "the last page is shortened to the target" do
      run = Core.new_run(:backfill, tracked(backfilled_count: 950))
      assert %{start: 950, count: 50} = Core.page_opts(run)
    end
  end

  describe "new_ids/2" do
    test "keeps order, drops stored ids and duplicates" do
      stored = MapSet.new(["b"])
      assert Core.new_ids(["a", "b", "c", "a"], stored) == ["a", "c"]
    end
  end

  describe "after_page/3 (incremental)" do
    setup do
      %{run: Core.new_run(:incremental, tracked(), page_size: 10, limit: 30)}
    end

    test "continues while a full page is entirely new", %{run: run} do
      page = ids(1..10)
      run = Core.after_page(run, page, page)
      assert %Run{start: 10, done: false} = run
      refute Core.done?(run)
    end

    test "stops when the page contains already stored ids", %{run: run} do
      page = ids(1..10)
      assert %Run{done: true, complete: false} = Core.after_page(run, page, ids(1..4))
    end

    test "stops at the end of the history", %{run: run} do
      page = ids(1..3)
      assert %Run{start: 3, done: true, complete: true} = Core.after_page(run, page, page)
    end

    test "stops on an empty page", %{run: run} do
      assert %Run{done: true} = Core.after_page(run, [], [])
    end

    test "stops at the incremental limit", %{run: run} do
      run =
        Enum.reduce(0..2, run, fn n, acc ->
          page = ids((n * 10 + 1)..(n * 10 + 10))
          Core.after_page(acc, page, page)
        end)

      assert %Run{start: 30, done: true} = run
      assert Core.done?(run)
    end
  end

  describe "after_page/3 (backfill)" do
    test "does not stop on already stored ids" do
      run = Core.new_run(:backfill, tracked(), page_size: 10)
      assert %Run{start: 10, done: false} = Core.after_page(run, ids(1..10), [])
    end

    test "is complete when the target is reached" do
      run = Core.new_run(:backfill, tracked(backfill_target: 15), page_size: 10)
      run = Core.after_page(run, ids(1..10), ids(1..10))
      assert %{start: 10, count: 5} = Core.page_opts(run)

      run = Core.after_page(run, ids(11..15), ids(11..15))
      assert %Run{start: 15, done: true, complete: true} = run
    end

    test "is complete when the history ends before the target" do
      run = Core.new_run(:backfill, tracked(), page_size: 100)
      assert %Run{done: true, complete: true, start: 42} = Core.after_page(run, ids(1..42), [])
    end
  end

  test "record/2 counts stored and failed matches" do
    run =
      Core.new_run(:incremental, tracked())
      |> Core.record(:stored)
      |> Core.record(:stored)
      |> Core.record(:failed)

    assert %Run{fetched: 2, failed: 1} = run
  end

  test "matches_for_requests/1 counts match + timeline plus one id page per 100" do
    assert Core.matches_for_requests(0) == 0
    assert Core.matches_for_requests(1) == 0
    assert Core.matches_for_requests(201) == 100
    assert Core.matches_for_requests(2_100) == 1_044
  end

  test "storable?/1 accepts only Solo/Duo" do
    assert Core.storable?(%{"info" => %{"queueId" => 420}})
    refute Core.storable?(%{"info" => %{"queueId" => 440}})
    refute Core.storable?(%{})
  end

  test "fatal?/1" do
    assert Core.fatal?(:unauthorized)
    assert Core.fatal?(:forbidden)
    refute Core.fatal?(:not_found)
    refute Core.fatal?(:rate_limited)
    refute Core.fatal?({:http_error, 500})
  end

  describe "request/3" do
    test "starts when nothing runs" do
      assert Core.request(nil, nil, :incremental) == {:start, :incremental}
    end

    test "ignores a request for the running mode" do
      assert Core.request(:incremental, nil, :incremental) == {:pending, nil}
      assert Core.request(:backfill, :incremental, :backfill) == {:pending, :incremental}
    end

    test "queues the other mode" do
      assert Core.request(:incremental, nil, :backfill) == {:pending, :backfill}
      assert Core.request(:backfill, nil, :incremental) == {:pending, :incremental}
    end
  end

  describe "status" do
    test "idle_status/4 takes settings from the tracked player" do
      t = tracked(auto_sync: true, backfill_done: true)

      assert %Status{
               puuid: "P",
               state: :idle,
               stored_total: 7,
               target: 1000,
               auto_sync: true,
               backfill_done: true,
               updated_at: @now
             } = Core.idle_status("P", t, 7, @now)

      assert %Status{state: :idle, target: nil, auto_sync: false} =
               Core.idle_status("X", nil, 0, @now)
    end

    test "running, finished and failed transitions" do
      run = Core.new_run(:backfill, tracked()) |> Core.record(:stored)

      assert %Status{state: :backfilling, mode: :backfill, fetched: 1, target: 1000} =
               running = Core.running_status(tracked(), run, 11, @now)

      assert running.stored_total == 11

      incremental = Core.new_run(:incremental, tracked())

      assert %Status{state: :syncing, mode: :incremental} =
               Core.running_status(tracked(), incremental, 0, @now)

      assert %Status{state: :idle, mode: :backfill, fetched: 1, backfill_done: true} =
               Core.finished_status(tracked(backfill_done: true), run, 11, @now)

      assert %Status{state: :error, error: :forbidden, mode: :backfill} =
               Core.failed_status(tracked(), run, :forbidden, 11, @now)

      assert %Status{state: :error, error: :boom, mode: nil} =
               Core.failed_status(tracked(), nil, :boom, 3, @now)
    end

    test "progress_percent/1" do
      assert Core.progress_percent(%Status{puuid: "P", stored_total: 250, target: 1000}) == 25
      assert Core.progress_percent(%Status{puuid: "P", stored_total: 2000, target: 1000}) == 100
      assert Core.progress_percent(%Status{puuid: "P", target: nil}) == nil
    end
  end

  describe "tracked player changes" do
    test "backfill stores the resume position per page and completion at the end" do
      run = %Run{mode: :backfill, limit: 1000, start: 200, complete: true}
      assert Core.page_changes(run) == %{backfilled_count: 200}

      assert Core.finished_changes(run, @now) ==
               %{backfilled_count: 200, backfill_done: true, last_synced_at: @now}
    end

    test "incremental only updates last_synced_at" do
      run = %Run{mode: :incremental, limit: 100, start: 100}
      assert Core.page_changes(run) == %{}
      assert Core.finished_changes(run, @now) == %{last_synced_at: @now}
    end
  end

  describe "due_for_auto_sync/3" do
    test "selects auto-sync players never synced or synced longer than the interval ago" do
      players = [
        tracked(puuid: "never", auto_sync: true),
        tracked(puuid: "old", auto_sync: true, last_synced_at: ~U[2026-12-14 11:40:00Z]),
        tracked(puuid: "exact", auto_sync: true, last_synced_at: ~U[2026-12-14 11:45:00Z]),
        tracked(puuid: "fresh", auto_sync: true, last_synced_at: ~U[2026-12-14 11:50:00Z]),
        tracked(puuid: "off", auto_sync: false)
      ]

      due = Core.due_for_auto_sync(players, @now, :timer.minutes(15))
      assert Enum.map(due, & &1.puuid) == ["never", "old", "exact"]
    end
  end

  test "sync_on_track?/3 skips players synced moments ago" do
    assert Core.sync_on_track?(tracked(), @now, 60_000)
    refute Core.sync_on_track?(tracked(last_synced_at: ~U[2026-12-14 11:59:30Z]), @now, 60_000)
    assert Core.sync_on_track?(tracked(last_synced_at: ~U[2026-12-14 11:59:00Z]), @now, 60_000)
  end

  test "tick_ms/1 checks at least every minute" do
    assert Core.tick_ms(:timer.minutes(15)) == 60_000
    assert Core.tick_ms(500) == 500
  end

  describe "default_player/1" do
    defp named(puuid, attrs \\ []),
      do: tracked([puuid: puuid, game_name: "N" <> puuid, tag_line: "EUW"] ++ attrs)

    test "nil without (named) players" do
      assert Core.default_player([]) == nil

      assert Core.default_player([tracked(puuid: "A"), tracked(puuid: "B", game_name: "X")]) ==
               nil
    end

    test "prefers auto_sync, then the longest backfill, then the puuid" do
      a = named("A")
      b = named("B", backfilled_count: 300)
      c = named("C", auto_sync: true, backfilled_count: 10)
      d = named("D", auto_sync: true, backfilled_count: 50)

      assert Core.default_player([a, b, c, d]) == d
      assert Core.default_player([a, b, c]) == c
      assert Core.default_player([a, b]) == b
      assert Core.default_player([named("Z"), a]) == a
    end

    test "skips players without name or tag" do
      unnamed = tracked(puuid: "A", auto_sync: true, backfilled_count: 999)
      assert Core.default_player([unnamed, named("B")]).puuid == "B"
    end
  end
end
