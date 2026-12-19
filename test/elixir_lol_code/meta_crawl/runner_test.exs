defmodule ElixirLolCode.MetaCrawl.RunnerTest do
  # Globale Memory-Stores und der benannte Runner → nicht async.
  use ExUnit.Case, async: false

  @moduletag :capture_log

  alias ElixirLolCode.Adapters.{CrawlStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.MetaCrawl
  alias ElixirLolCode.MetaCrawl.{MatchJob, Runner, Status}

  defmodule BrokenRiot do
    @moduledoc false
    # match-v5 liefert je nach Match-ID einen Fehler.
    def match("EUW1_HTTP500", _region), do: {:error, {:http_error, 500}}
    def match("EUW1_UNAUTHORIZED", _region), do: {:error, :unauthorized}
    def match("EUW1_LIMITED", _region), do: {:error, :rate_limited}
    def match(match_id, region), do: ElixirLolCode.Adapters.RiotFake.match(match_id, region)
    def timeline(match_id, region), do: ElixirLolCode.Adapters.RiotFake.timeline(match_id, region)
  end

  setup do
    CrawlStoreMemory.reset()
    MetaStoreMemory.reset()
    :ok = MetaCrawl.subscribe()
    :ok
  end

  defp job(match_id, attrs \\ []) do
    struct!(
      %MatchJob{match_id: match_id, region: "europe", tier: "GOLD", source_puuid: "SRC"},
      attrs
    )
  end

  defp start_runner(opts \\ []) do
    test = self()

    defaults = [
      initial_delay_ms: 0,
      idle_ms: 60_000,
      error_ms: 60_000,
      rate_limited_ms: 60_000,
      plan: fn now ->
        send(test, {:planned, now})
        {:ok, 0}
      end,
      feedback: fn job, participants, _now ->
        send(test, {:feedback, job.match_id, participants})
        :ok
      end
    ]

    start_supervised!({Runner, Keyword.merge(defaults, opts)})
  end

  defp await_status(fun) do
    receive do
      {:meta_crawl, %Status{} = status} ->
        if fun.(status), do: status, else: await_status(fun)
    after
      1_000 -> flunk("no matching status, last: #{inspect(MetaCrawl.status())}")
    end
  end

  test "works off the queue: fetches, ingests, finishes and feeds back all participants" do
    test = self()
    2 = CrawlStoreMemory.enqueue_matches([job("EUW1_7000000001"), job("EUW1_7000000003")])

    start_runner(
      ingest: fn match, timeline, tier ->
        send(test, {:ingest, match["metadata"]["matchId"], timeline != nil, tier})
        ElixirLolCode.Meta.Ingest.ingest(match, timeline, tier)
      end
    )

    assert_receive {:planned, %DateTime{}}
    assert_receive {:ingest, "EUW1_7000000001", true, "GOLD"}
    # Ohne Timeline-Fixture: Timeline nil, Spiel wird trotzdem ausgewertet.
    assert_receive {:ingest, "EUW1_7000000003", false, "GOLD"}

    assert_receive {:feedback, "EUW1_7000000001", participants}
    assert length(participants) == 2
    assert Enum.all?(participants, &match?(%{puuid: _, role: _, champion: _}, &1))
    assert_receive {:feedback, "EUW1_7000000003", [_, _]}

    status = await_status(&(&1.state == :waiting and &1.counts.pending == 0))
    assert CrawlStoreMemory.next_matches(10) == []
    assert status.counts.done + status.counts.skipped == 2
  end

  test "deleted matches are skipped without feedback" do
    1 = CrawlStoreMemory.enqueue_matches([job("EUW1_GONE")])
    start_runner()

    await_status(&(&1.counts.pending == 0))
    assert CrawlStoreMemory.counts().skipped == 1
    refute_received {:feedback, _, _}
  end

  test "Riot errors count as a failed attempt and set last_error" do
    1 = CrawlStoreMemory.enqueue_matches([job("EUW1_HTTP500")])
    start_runner(riot_api: BrokenRiot)

    status = await_status(&(&1.state == :error))
    assert status.last_error == "Riot-API: HTTP 500"
    assert [%MatchJob{attempts: 1, status: :pending}] = CrawlStoreMemory.next_matches(1)
    assert MetaCrawl.status().state == :error
  end

  test "an expired key does not burn the job's attempts" do
    1 = CrawlStoreMemory.enqueue_matches([job("EUW1_UNAUTHORIZED")])
    start_runner(riot_api: BrokenRiot)

    status = await_status(&(&1.state == :error))
    assert status.last_error =~ "API-Key"
    assert [%MatchJob{attempts: 0}] = CrawlStoreMemory.next_matches(1)
  end

  test "missing item data leaves the job open without an attempt" do
    1 = CrawlStoreMemory.enqueue_matches([job("EUW1_7000000001")])
    start_runner(ingest: fn _match, _timeline, _tier -> {:error, :no_item_data} end)

    status = await_status(&(&1.state == :error))
    assert status.last_error =~ "Item-Daten"
    assert [%MatchJob{attempts: 0, status: :pending}] = CrawlStoreMemory.next_matches(1)
    refute_received {:feedback, _, _}
  end

  test "rate limits leave the job open and wait" do
    1 = CrawlStoreMemory.enqueue_matches([job("EUW1_LIMITED")])
    runner = start_runner(riot_api: BrokenRiot)

    assert_receive {:planned, _}
    # Nach dem Schritt wartet der Runner (rate_limited_ms) statt erneut zu planen.
    refute_receive {:planned, _}, 200
    assert %{state: :waiting} = Runner.info(runner)
    assert [%MatchJob{attempts: 0}] = CrawlStoreMemory.next_matches(1)
  end

  test "planner errors without work are reported" do
    start_runner(plan: fn _now -> {:error, {:http_error, 503}} end)

    status = await_status(&(&1.state == :error))
    assert status.last_error == "Riot-API: HTTP 503"
  end

  test "a full queue is not refilled by the planner" do
    jobs = for n <- 1..20, do: job("EUW1_GONE_#{n}")
    20 = CrawlStoreMemory.enqueue_matches(jobs)
    start_runner()

    # Der erste Schritt sieht 20 offene Spiele → kein Planen; danach sind es 19.
    assert_receive {:planned, _}
    assert CrawlStoreMemory.counts().skipped >= 1
  end

  describe "pause/resume" do
    test "pausing is stored and survives a restart; resume continues" do
      1 = CrawlStoreMemory.enqueue_matches([job("EUW1_7000000001")])
      :ok = CrawlStoreMemory.put_state("runner", %{"paused" => true})
      start_runner()

      assert MetaCrawl.status().state == :paused
      refute_receive {:planned, _}, 100
      assert CrawlStoreMemory.counts().pending == 1

      :ok = MetaCrawl.resume()
      assert CrawlStoreMemory.get_state("runner") == %{"paused" => false}
      assert_receive {:feedback, "EUW1_7000000001", _}

      :ok = MetaCrawl.pause()
      assert CrawlStoreMemory.get_state("runner") == %{"paused" => true}
      await_status(&(&1.state == :paused))
      assert MetaCrawl.status().state == :paused
    end

    test "a step that is running while pausing finishes, then the runner stays paused" do
      test = self()
      1 = CrawlStoreMemory.enqueue_matches([job("EUW1_7000000001")])

      start_runner(
        plan: fn _now ->
          send(test, {:planning, self()})

          receive do
            :go -> {:ok, 0}
          end
        end
      )

      assert_receive {:planning, step}
      :ok = MetaCrawl.pause()
      send(step, :go)

      assert_receive {:feedback, "EUW1_7000000001", _}
      Process.sleep(50)
      assert MetaCrawl.status().state == :paused
    end
  end

  describe "without a running runner" do
    test "status is :disabled with the store counts" do
      1 = CrawlStoreMemory.enqueue_matches([job("EUW1_7000000001")])

      assert %Status{state: :disabled, counts: %{pending: 1}, patches: []} = MetaCrawl.status()
    end

    test "pause/resume only remember the switch" do
      :ok = MetaCrawl.pause()
      assert CrawlStoreMemory.get_state("runner") == %{"paused" => true}
      assert_receive {:meta_crawl, %Status{state: :disabled}}

      :ok = MetaCrawl.resume()
      assert CrawlStoreMemory.get_state("runner") == %{"paused" => false}
    end
  end

  test "the supervisor starts the runner only when enabled" do
    assert {:ok, {_flags, []}} = ElixirLolCode.MetaCrawl.Supervisor.init(enabled: false)

    assert {:ok, {_flags, [%{id: Runner}]}} =
             ElixirLolCode.MetaCrawl.Supervisor.init(enabled: true)

    # Im Test ist der Crawler per Config aus.
    assert Supervisor.which_children(ElixirLolCode.MetaCrawl.Supervisor) == []
  end
end
