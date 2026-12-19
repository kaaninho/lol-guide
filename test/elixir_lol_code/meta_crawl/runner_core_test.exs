defmodule ElixirLolCode.MetaCrawl.Runner.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.MetaCrawl.Runner.Core
  alias ElixirLolCode.MetaCrawl.Status

  @now ~U[2026-12-19 12:00:00Z]
  @now_ms 1_000_000_000
  @hour 3_600_000

  defp ctx(opts \\ []), do: %{now: @now, now_ms: @now_ms, opts: Core.opts(opts)}
  defp info(attrs \\ []), do: Enum.into(attrs, Core.initial_info(nil, ~U[2026-12-19 11:00:00Z]))

  describe "initial_info/2 and saved state" do
    test "paused flag from the stored runner state" do
      assert Core.initial_info(%{"paused" => true}, @now).state == :paused
      assert Core.initial_info(%{"paused" => false}, @now).state == :waiting
      assert Core.initial_info(nil, @now).state == :waiting
      assert Core.saved_state(true) == %{"paused" => true}
    end
  end

  describe "opts/1" do
    test "merges known keys over the defaults" do
      opts = Core.opts(idle_ms: 5, name: :ignored)
      assert opts.idle_ms == 5
      assert opts.low_water == 20
      refute Map.has_key?(opts, :name)
    end
  end

  test "plan?/2 refills below the low-water mark" do
    assert Core.plan?(0, Core.opts([]))
    assert Core.plan?(19, Core.opts([]))
    refute Core.plan?(20, Core.opts([]))
  end

  test "job_status/1 maps ingest results" do
    assert Core.job_status(:ok) == :done
    assert Core.job_status(:duplicate) == :skipped
    assert Core.job_status({:skipped, :wrong_queue}) == :skipped
    assert Core.job_status({:error, :db}) == :failed
    assert Core.job_status({:error, :no_item_data}) == :keep
  end

  test "fetch_error/1 decides what a Riot error means for the job" do
    assert Core.fetch_error(:not_found) == :skip
    assert Core.fetch_error(:rate_limited) == :retry
    assert Core.fetch_error(:unauthorized) == :keep
    assert Core.fetch_error(:forbidden) == :keep
    assert Core.fetch_error({:transport_error, :timeout}) == :keep
    assert Core.fetch_error({:http_error, 500}) == :fail
  end

  describe "after_step/3" do
    test "a counted match keeps going immediately and is remembered for the hour" do
      {info, wait} = Core.after_step(info(), {:processed, :done}, ctx())
      assert wait == 0
      assert info.state == :running
      assert info.done_at == [@now_ms]
      assert info.updated_at == @now
    end

    test "a skipped match keeps going but does not count" do
      {info, 0} = Core.after_step(info(), {:processed, :skipped}, ctx())
      assert info.state == :running
      assert info.done_at == []
    end

    test "no work waits idle_ms" do
      assert {%{state: :waiting}, 30_000} = Core.after_step(info(), :idle, ctx())
      assert {_, 7} = Core.after_step(info(), :idle, ctx(idle_ms: 7))
    end

    test "rate limit waits rate_limited_ms without counting as error" do
      {info, wait} = Core.after_step(info(consecutive_errors: 2), :rate_limited, ctx())
      assert wait == 120_000
      assert info.state == :waiting
      assert info.consecutive_errors == 2
    end

    test "errors back off exponentially up to max_error_ms and set a message" do
      opts = [error_ms: 100, max_error_ms: 350]
      {i1, w1} = Core.after_step(info(), {:error, {:http_error, 503}}, ctx(opts))
      {i2, w2} = Core.after_step(i1, {:error, {:http_error, 503}}, ctx(opts))
      {i3, w3} = Core.after_step(i2, {:processed, :failed}, ctx(opts))

      assert {w1, w2, w3} == {100, 200, 350}
      assert i1.state == :error
      assert i1.last_error == "Riot-API: HTTP 503"
      assert i3.last_error == "Spiel konnte nicht ausgewertet werden"
      assert i3.consecutive_errors == 3
    end

    test "success after errors resets the error state" do
      {failed, _} = Core.after_step(info(), {:error, :boom}, ctx())
      {info, 0} = Core.after_step(failed, {:processed, :done}, ctx())
      assert info.state == :running
      assert info.last_error == nil
      assert info.consecutive_errors == 0
    end

    test "drops timestamps older than an hour" do
      old = info(done_at: [@now_ms - @hour - 1, @now_ms - 10])
      {info, _} = Core.after_step(old, :idle, ctx())
      assert info.done_at == [@now_ms - 10]
    end
  end

  test "backoff_ms/2" do
    opts = Core.opts(error_ms: 30_000, max_error_ms: 600_000)

    assert Enum.map(1..6, &Core.backoff_ms(&1, opts)) ==
             [30_000, 60_000, 120_000, 240_000, 480_000, 600_000]

    assert Core.backoff_ms(1_000, opts) == 600_000
  end

  test "count_last_hour/2" do
    assert Core.count_last_hour([@now_ms, @now_ms - @hour + 1, @now_ms - @hour], @now_ms) == 2
    assert Core.count_last_hour([], @now_ms) == 0
  end

  test "broadcast?/5 on state change, otherwise throttled" do
    opts = Core.opts(broadcast_ms: 2_000)
    assert Core.broadcast?(:waiting, :running, @now_ms, @now_ms, opts)
    assert Core.broadcast?(:running, :running, nil, @now_ms, opts)
    refute Core.broadcast?(:running, :running, @now_ms - 1_999, @now_ms, opts)
    assert Core.broadcast?(:running, :running, @now_ms - 2_000, @now_ms, opts)
  end

  describe "status/4" do
    @counts %{players: 3, pending: 4, done: 5, skipped: 1, failed: 0}
    @patches [%{patch: "16.24", tier: "GOLD", games: 5}]

    test "without runner: disabled with store counts" do
      assert Core.status(nil, @counts, @patches, @now_ms) ==
               %Status{state: :disabled, counts: @counts, patches: @patches}
    end

    test "with runner info" do
      info = info(state: :error, last_error: "x", done_at: [@now_ms - 1, @now_ms - @hour - 5])

      assert %Status{
               state: :error,
               counts: @counts,
               patches: @patches,
               matches_last_hour: 1,
               last_error: "x",
               updated_at: ~U[2026-12-19 11:00:00Z]
             } = Core.status(info, @counts, @patches, @now_ms)
    end

    test "the store's count of the last hour wins over the runner's timestamps" do
      info = info(done_at: [@now_ms - 1])
      assert %Status{matches_last_hour: 42} = Core.status(info, @counts, @patches, @now_ms, 42)
      assert %Status{matches_last_hour: 7} = Core.status(nil, @counts, @patches, @now_ms, 7)
    end
  end

  describe "participants/1" do
    test "puuid, role and champion of every participant" do
      raw = %{
        "info" => %{
          "participants" => [
            %{"puuid" => "A", "teamPosition" => "MIDDLE", "championName" => "Ahri"},
            %{"puuid" => "B", "teamPosition" => "", "championName" => "Zed"},
            %{"puuid" => "C", "championName" => "Lux"},
            %{"teamPosition" => "TOP", "championName" => "Nobody"}
          ]
        }
      }

      assert Core.participants(raw) == [
               %{puuid: "A", role: "MIDDLE", champion: "Ahri"},
               %{puuid: "B", role: nil, champion: "Zed"},
               %{puuid: "C", role: nil, champion: "Lux"}
             ]
    end

    test "malformed match → no participants" do
      assert Core.participants(%{}) == []
      assert Core.participants(%{"info" => %{}}) == []
    end
  end

  test "format_error/1 gives German messages" do
    assert Core.format_error(:unauthorized) =~ "API-Key"
    assert Core.format_error({:http_error, 500}) == "Riot-API: HTTP 500"
    assert Core.format_error({:transport_error, :timeout}) =~ "Netzwerkfehler"
    assert Core.format_error(:whatever) =~ "Fehler"
  end
end
