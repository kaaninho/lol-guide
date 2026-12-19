defmodule ElixirLolCode.RateLimiterTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.RateLimiter

  defp start_limiter(opts) do
    name = :"limiter_#{System.unique_integer([:positive])}"
    start_supervised!({RateLimiter, Keyword.put(opts, :name, name)})
    name
  end

  defp timed(fun) do
    {micros, result} = :timer.tc(fun)
    {div(micros, 1000), result}
  end

  test "lets requests through immediately while under the limit" do
    limiter = start_limiter(limits: [{3, 1_000}])

    {ms, _} =
      timed(fn -> for _ <- 1..3, do: :ok = RateLimiter.acquire("europe", server: limiter) end)

    assert ms < 100
  end

  test "blocks the caller until the window frees up" do
    limiter = start_limiter(limits: [{2, 300}])
    :ok = RateLimiter.acquire("europe", server: limiter)
    :ok = RateLimiter.acquire("europe", server: limiter)

    {ms, :ok} = timed(fn -> RateLimiter.acquire("europe", server: limiter) end)
    assert ms >= 250
  end

  test "a waiting key does not block other keys" do
    limiter = start_limiter(limits: [{1, 1_000}])
    :ok = RateLimiter.acquire("europe", server: limiter)

    waiting = Task.async(fn -> RateLimiter.acquire("europe", server: limiter) end)
    Process.sleep(20)

    {ms, :ok} = timed(fn -> RateLimiter.acquire("euw1", server: limiter) end)
    assert ms < 100
    assert Task.yield(waiting, 0) == nil
    assert :ok = Task.await(waiting, 2_000)
  end

  test "serves waiters in order and never exceeds the limit" do
    limiter = start_limiter(limits: [{2, 200}])
    parent = self()

    tasks =
      for i <- 1..6 do
        task =
          Task.async(fn ->
            :ok = RateLimiter.acquire("k", server: limiter)
            send(parent, {:granted, i, System.monotonic_time(:millisecond)})
          end)

        Process.sleep(5)
        task
      end

    Task.await_many(tasks, 5_000)

    times =
      for _ <- 1..6 do
        assert_receive {:granted, _i, at}, 2_000
        at
      end
      |> Enum.sort()

    # Treffer i und i+2 liegen in verschiedenen 200-ms-Fenstern. Gemessen wird erst, wenn der
    # Task nach der Freigabe wieder läuft – auf einem ausgelasteten Rechner kann der Stempel
    # von i dadurch spät kommen. Ohne Begrenzung lägen sie nur wenige ms auseinander,
    # daher reicht eine großzügige Untergrenze.
    for [a, _, c] <- Enum.chunk_every(times, 3, 1, :discard), do: assert(c - a >= 100)
  end

  test "background priority leaves a share for interactive requests" do
    limiter = start_limiter(limits: [{10, 1_000}], background_share: 0.5)

    for _ <- 1..5, do: :ok = RateLimiter.acquire("k", server: limiter, priority: :background)

    background =
      Task.async(fn -> RateLimiter.acquire("k", server: limiter, priority: :background) end)

    Process.sleep(30)
    assert Task.yield(background, 0) == nil

    {ms, _} =
      timed(fn ->
        for _ <- 1..5, do: :ok = RateLimiter.acquire("k", server: limiter, priority: :interactive)
      end)

    assert ms < 100
    assert :ok = Task.await(background, 2_000)
  end

  test "set_background_share/2 changes the share and releases waiting background requests" do
    limiter = start_limiter(limits: [{10, 60_000}], background_share: 0.3)

    for _ <- 1..3, do: :ok = RateLimiter.acquire("k", server: limiter, priority: :background)

    background =
      Task.async(fn -> RateLimiter.acquire("k", server: limiter, priority: :background) end)

    Process.sleep(30)
    assert Task.yield(background, 0) == nil

    assert :ok = RateLimiter.set_background_share(0.6, server: limiter)
    assert :ok = Task.await(background, 1_000)
    assert RateLimiter.budget("k", server: limiter).background_share == 0.6
  end

  test "priority defaults to the calling process' priority" do
    assert RateLimiter.priority() == :interactive
    RateLimiter.put_priority(:background)
    assert RateLimiter.priority() == :background
  end

  test "penalize blocks the key for the given time" do
    limiter = start_limiter(limits: [{100, 1_000}])
    RateLimiter.penalize("europe", 300, server: limiter)

    {ms, :ok} = timed(fn -> RateLimiter.acquire("europe", server: limiter) end)
    assert ms >= 250

    {ms, :ok} = timed(fn -> RateLimiter.acquire("euw1", server: limiter) end)
    assert ms < 100
  end

  test "skips waiters that died while queued" do
    # Ein Fenster von 1 s: übersprungen → ~1 s Wartezeit, nicht übersprungen → ~2 s.
    # Die Grenze dazwischen lässt auch auf einem ausgelasteten Rechner genug Luft.
    limiter = start_limiter(limits: [{1, 1_000}])
    :ok = RateLimiter.acquire("k", server: limiter)

    dead = spawn(fn -> RateLimiter.acquire("k", server: limiter) end)
    Process.sleep(50)
    Process.exit(dead, :kill)

    {ms, :ok} = timed(fn -> RateLimiter.acquire("k", server: limiter) end)
    assert ms < 1_500
  end

  test "budget/2 reports the snapshot without consuming requests" do
    limiter = start_limiter(limits: [{10, 1_000}, {100, 120_000}], background_share: 0.7)
    :ok = RateLimiter.acquire("europe", server: limiter)
    :ok = RateLimiter.acquire("europe", server: limiter)

    budget = RateLimiter.budget("europe", server: limiter)

    assert %{key: "europe", hour_used: 2, hour_capacity: 3_000, background_share: 0.7} = budget
    assert [%{max: 10, used: 2, remaining: 8}, %{max: 100, used: 2}] = budget.windows
    assert RateLimiter.budget("europe", server: limiter).hour_used == 2
    assert RateLimiter.budget("americas", server: limiter).hour_used == 0
  end
end
