defmodule ElixirLolCode.Adapters.RiotRateLimitedTest do
  # Modifies global app env -> not async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.{RiotFake, RiotRateLimited}
  alias ElixirLolCode.RateLimiter

  setup do
    limiter = :riot_rate_limited_test_limiter
    start_supervised!({RateLimiter, name: limiter, limits: [{2, 300}]})

    old_inner = Application.get_env(:elixir_lol_code, :riot_api_inner)
    old_config = Application.get_env(:elixir_lol_code, RiotRateLimited)
    Application.put_env(:elixir_lol_code, :riot_api_inner, RiotFake)
    Application.put_env(:elixir_lol_code, RiotRateLimited, limiter: limiter, penalty_ms: 300)

    on_exit(fn ->
      Application.put_env(:elixir_lol_code, :riot_api_inner, old_inner)

      if old_config,
        do: Application.put_env(:elixir_lol_code, RiotRateLimited, old_config),
        else: Application.delete_env(:elixir_lol_code, RiotRateLimited)
    end)

    :ok
  end

  defp timed(fun) do
    {micros, result} = :timer.tc(fun)
    {div(micros, 1000), result}
  end

  test "delegates every callback to the inner adapter" do
    assert RiotRateLimited.summoner_by_puuid("p", "euw1") ==
             RiotFake.summoner_by_puuid("p", "euw1")

    assert RiotRateLimited.account_by_riot_id("Name", "EUW", "europe") ==
             RiotFake.account_by_riot_id("Name", "EUW", "europe")

    assert RiotRateLimited.league_entries_by_puuid("p", "kr") ==
             RiotFake.league_entries_by_puuid("p", "kr")

    assert RiotRateLimited.league_entries_by_tier("euw1", "SILVER", "IV", 1) ==
             RiotFake.league_entries_by_tier("euw1", "SILVER", "IV", 1)

    assert RiotRateLimited.match_ids_by_puuid("p", "asia", 2) ==
             RiotFake.match_ids_by_puuid("p", "asia", 2)

    assert RiotRateLimited.match("EUW1_7000000001", "sea") ==
             RiotFake.match("EUW1_7000000001", "sea")

    assert RiotRateLimited.match_ids_page("p", "americas", %{start: 0, count: 5, queue: 420}) ==
             RiotFake.match_ids_page("p", "americas", %{start: 0, count: 5, queue: 420})

    assert RiotRateLimited.timeline("EUW1_7000000001", "europe") ==
             RiotFake.timeline("EUW1_7000000001", "europe")

    assert RiotRateLimited.active_game("PUUID-ME", "euw1") ==
             RiotFake.active_game("PUUID-ME", "euw1")

    assert RiotRateLimited.champion_masteries_top("p", "euw1", 3) ==
             RiotFake.champion_masteries_top("p", "euw1", 3)

    assert RiotRateLimited.champion_mastery_by_champion("p", "euw1", 238) ==
             RiotFake.champion_mastery_by_champion("p", "euw1", 238)
  end

  test "limits per host" do
    {fast, _} =
      timed(fn ->
        RiotRateLimited.match("EUW1_7000000001", "europe")
        RiotRateLimited.match("EUW1_7000000002", "europe")
        RiotRateLimited.summoner_by_puuid("p", "euw1")
      end)

    assert fast < 100

    {slow, {:ok, _}} = timed(fn -> RiotRateLimited.timeline("EUW1_7000000001", "Europe") end)
    assert slow >= 250
  end

  test "penalizes the host after a rate-limited response" do
    assert {:error, :rate_limited} = RiotRateLimited.account_by_riot_id("Limited", "X", "asia")

    {ms, {:ok, _}} = timed(fn -> RiotRateLimited.account_by_riot_id("Ok", "X", "asia") end)
    assert ms >= 250
  end
end
