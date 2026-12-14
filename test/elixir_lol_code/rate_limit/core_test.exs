defmodule ElixirLolCode.RateLimit.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.RateLimit.Core

  @riot [{20, 1_000}, {100, 120_000}]

  # Verbucht n Requests zum Zeitpunkt `at` (muss erlaubt sein).
  defp take(state, key, at, n \\ 1) do
    Enum.reduce(1..n, state, fn _, acc ->
      assert {:ok, acc} = Core.check(acc, key, at)
      acc
    end)
  end

  describe "new/1" do
    test "rejects invalid limits" do
      assert_raise ArgumentError, fn -> Core.new([{0, 1_000}]) end
      assert_raise ArgumentError, fn -> Core.new([{1, -1}]) end
    end
  end

  describe "check/3 with a single limit" do
    test "allows up to max requests in the window, then waits" do
      state = Core.new([{3, 1_000}]) |> take("k", 0, 3)
      assert {:wait, 1_000} = Core.check(state, "k", 0)
      assert {:wait, 500} = Core.check(state, "k", 500)
      assert {:wait, 1} = Core.check(state, "k", 999)
      assert {:ok, _} = Core.check(state, "k", 1_000)
    end

    test "is a sliding window, not a fixed one" do
      state =
        Core.new([{2, 1_000}])
        |> take("k", 0)
        |> take("k", 600)

      # bei 1000 fällt der Treffer von 0 heraus, der von 600 erst bei 1600
      assert {:ok, state} = Core.check(state, "k", 1_000)
      assert {:wait, 600} = Core.check(state, "k", 1_000)
      assert {:wait, 100} = Core.check(state, "k", 1_500)
      assert {:ok, _} = Core.check(state, "k", 1_600)
    end

    test "a failed check does not consume budget" do
      state = Core.new([{1, 1_000}]) |> take("k", 0)
      assert {:wait, _} = Core.check(state, "k", 10)
      assert {:wait, _} = Core.check(state, "k", 20)
      assert Core.usage(state, "k", 20, 1_000) == 1
    end
  end

  describe "check/3 with several limits (Riot dev key)" do
    test "short window: 20 per second" do
      state = Core.new(@riot) |> take("europe", 0, 20)
      assert {:wait, 1_000} = Core.check(state, "europe", 0)
      assert {:ok, _} = Core.check(state, "europe", 1_000)
    end

    test "long window: 100 per two minutes dominates" do
      state =
        Enum.reduce(0..4, Core.new(@riot), fn second, acc ->
          take(acc, "europe", second * 1_000, 20)
        end)

      assert Core.usage(state, "europe", 4_000, 120_000) == 100
      # kurzes Fenster wäre frei, langes nicht: erster Treffer (t=0) fällt bei 120_000 heraus
      assert {:wait, wait} = Core.check(state, "europe", 10_000)
      assert wait == 110_000
      assert {:wait, _} = Core.check(state, "europe", 119_999)
      assert {:ok, _} = Core.check(state, "europe", 120_000)
    end

    test "returns the maximum wait over all limits" do
      state = Core.new([{1, 1_000}, {2, 10_000}]) |> take("k", 0) |> take("k", 1_000)
      assert {:wait, 9_000} = Core.check(state, "k", 1_000)
    end
  end

  describe "keys are independent" do
    test "exhausting one key does not affect another" do
      state = Core.new([{1, 1_000}]) |> take("europe", 0)
      assert {:wait, _} = Core.check(state, "europe", 0)
      assert {:ok, _} = Core.check(state, "euw1", 0)
    end
  end

  describe "share option" do
    test "limits a request class to a fraction of each limit" do
      state = Core.new([{10, 1_000}]) |> take("k", 0, 8)
      assert {:wait, 1_000} = Core.check(state, "k", 0, share: 0.8)
      assert {:ok, state} = Core.check(state, "k", 0)
      assert {:ok, state} = Core.check(state, "k", 0)
      assert {:wait, _} = Core.check(state, "k", 0)
    end

    test "always allows at least one request per window" do
      state = Core.new([{2, 1_000}])
      assert {:ok, state} = Core.check(state, "k", 0, share: 0.1)
      assert {:wait, _} = Core.check(state, "k", 0, share: 0.1)
    end
  end

  describe "penalize/3" do
    test "blocks the key until the given time" do
      state = Core.new(@riot) |> Core.penalize("europe", 5_000)
      assert {:wait, 5_000} = Core.check(state, "europe", 0)
      assert {:wait, 1} = Core.check(state, "europe", 4_999)
      assert {:ok, _} = Core.check(state, "europe", 5_000)
      assert {:ok, _} = Core.check(state, "euw1", 0)
    end

    test "keeps the longer of two penalties" do
      state = Core.new(@riot) |> Core.penalize("k", 5_000) |> Core.penalize("k", 2_000)
      assert {:wait, 5_000} = Core.check(state, "k", 0)

      state = Core.penalize(state, "k", 8_000)
      assert {:wait, 8_000} = Core.check(state, "k", 0)
    end

    test "penalty and window waits combine to the maximum" do
      state = Core.new([{1, 10_000}]) |> take("k", 0) |> Core.penalize("k", 2_000)
      assert {:wait, 10_000} = Core.check(state, "k", 0)
    end
  end

  describe "prune_all/2" do
    test "drops idle keys and keeps active ones" do
      state =
        Core.new([{5, 1_000}])
        |> take("old", 0)
        |> take("new", 900)
        |> Core.penalize("blocked", 5_000)
        |> Core.prune_all(1_500)

      assert Map.keys(state.keys) |> Enum.sort() == ["blocked", "new"]
    end
  end

  test "stored hits stay bounded by the longest window" do
    state =
      Enum.reduce(0..999, Core.new([{2, 100}]), fn t, acc ->
        case Core.check(acc, "k", t * 10) do
          {:ok, acc} -> acc
          {:wait, _} -> acc
        end
      end)

    assert length(state.keys["k"].hits) <= 2
  end
end
