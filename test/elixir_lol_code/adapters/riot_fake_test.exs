defmodule ElixirLolCode.Adapters.RiotFakeTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Adapters.RiotFake

  defp page(opts), do: RiotFake.match_ids_page("p", "europe", Map.merge(%{start: 0}, opts))

  test "match_ids_page pages over match_ids.json" do
    assert {:ok, ["EUW1_7000000002", "EUW1_7000000001"]} = page(%{count: 2})
    assert {:ok, ["EUW1_7000000003"]} = page(%{start: 2, count: 2})
    assert {:ok, []} = page(%{start: 3, count: 2})
  end

  test "match_ids_page filters by queue" do
    assert {:ok, ["EUW1_7000000002", "EUW1_7000000001"]} = page(%{count: 100, queue: 420})
    assert {:ok, ["EUW1_7000000003"]} = page(%{count: 100, queue: 440})
    assert {:ok, ["EUW1_7000000001"]} = page(%{start: 1, count: 100, queue: 420})
  end

  test "timeline reads the fixture or returns :not_found" do
    assert {:ok, %{}} = RiotFake.timeline("EUW1_7000000001", "europe")
    assert {:error, :not_found} = RiotFake.timeline("EUW1_7000000003", "europe")
  end
end
