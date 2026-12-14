defmodule ElixirLolCode.Adapters.MatchStoreEctoTest do
  use ElixirLolCode.DataCase, async: false
  use ElixirLolCode.MatchStoreContract, store: ElixirLolCode.Adapters.MatchStoreEcto

  alias ElixirLolCode.Adapters.MatchStoreEcto
  alias ElixirLolCode.Adapters.MatchStoreEcto.{Match, PlayerGameRow}

  describe "persistence details" do
    test "stores raw match, raw timeline and one row per participant" do
      {match_id, raw, timeline, games} = fixture_match(1)
      assert :ok = MatchStoreEcto.store_match(match_id, raw, timeline, games)

      match = Repo.get!(Match, match_id)
      assert match.raw_match == raw
      assert match.raw_timeline == timeline
      assert match.queue_id == 420
      assert match.patch == "16.24"
      assert match.duration_seconds == 1845
      assert match.ended_at == ~U[2025-12-12 11:46:40.000000Z]

      assert Repo.aggregate(from(g in PlayerGameRow, where: g.match_id == ^match_id), :count) ==
               2
    end

    test "match without timeline stores nil timeline" do
      {match_id, raw, nil, games} = fixture_match(3)
      assert :ok = MatchStoreEcto.store_match(match_id, raw, nil, games)
      assert Repo.get!(Match, match_id).raw_timeline == nil
    end

    test "failing insert rolls back the whole match" do
      {match_id, raw, timeline, [game | _]} = fixture_match(1)

      assert {:error, _} = MatchStoreEcto.store_match(match_id, raw, timeline, [game, game])
      assert MatchStoreEcto.stored_match_ids([match_id]) == MapSet.new()
    end

    test "player_games/2 uses two queries regardless of the number of games" do
      for i <- 1..5, do: store!(full_match("EUW1_N#{i}", 1_765_000_000_000 + i * 1000))

      assert count_queries(fn -> MatchStoreEcto.player_games(@me) end) == 2
    end
  end

  defp count_queries(fun) do
    handler = "count-queries-#{System.unique_integer()}"
    parent = self()

    :telemetry.attach(
      handler,
      [:elixir_lol_code, :repo, :query],
      fn _, _, _, _ ->
        send(parent, :query)
      end,
      nil
    )

    try do
      fun.()
      count_messages(0)
    after
      :telemetry.detach(handler)
    end
  end

  defp count_messages(acc) do
    receive do
      :query -> count_messages(acc + 1)
    after
      0 -> acc
    end
  end
end

defmodule ElixirLolCode.Adapters.MatchStoreMemoryContractTest do
  # Gleicher Vertrag gegen den In-Memory-Adapter: beide Adapter verhalten sich gleich.
  use ExUnit.Case, async: false
  use ElixirLolCode.MatchStoreContract, store: ElixirLolCode.Adapters.MatchStoreMemory

  setup do
    ElixirLolCode.Adapters.MatchStoreMemory.reset()
    :ok
  end
end
