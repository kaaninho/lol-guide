defmodule ElixirLolCode.LaneDetailsTest do
  use ExUnit.Case, async: false

  import ElixirLolCode.MatchStoreContract, only: [fixture_match: 1, full_match: 2]

  alias ElixirLolCode.Adapters.{LaneStoreMemory, MatchStoreMemory}
  alias ElixirLolCode.LaneDetails

  @me "PUUID-ME"

  setup do
    MatchStoreMemory.reset()
    LaneStoreMemory.reset()
    :ok
  end

  defp store!({match_id, raw, timeline, games}),
    do: :ok = MatchStoreMemory.store_match(match_id, raw, timeline, games)

  defp progress_recorder do
    parent = self()
    fn done, total -> send(parent, {:progress, done, total}) end
  end

  defp progress_messages(acc \\ []) do
    receive do
      {:progress, done, total} -> progress_messages([{done, total} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "derives missing games once, skips games without timeline" do
    store!(fixture_match(1))
    store!(fixture_match(2))
    # Queue 440 → gehört nicht zur Solo/Duo-Auswertung
    store!(fixture_match(3))
    # Ohne Timeline → übersprungen
    store!(full_match("EUW1_NOTL", 1_765_000_000_000))

    assert {:ok, %{derived: 2, skipped: 1}} =
             LaneDetails.derive_missing(@me, on_progress: progress_recorder())

    assert progress_messages() == [{0, 3}, {3, 3}]

    assert Enum.map(LaneDetails.lane_games(@me), & &1.match_id) ==
             ["EUW1_7000000002", "EUW1_7000000001"]

    # Zweiter Aufruf: nichts mehr zu tun, kein Fortschritt.
    assert {:ok, %{derived: 0, skipped: 0}} =
             LaneDetails.derive_missing(@me, on_progress: progress_recorder())

    assert progress_messages() == []
  end

  test "works in batches of 25 and reports progress per batch" do
    for i <- 1..30, do: store!(full_match("EUW1_B#{i}", 1_765_000_000_000 + i * 1000))

    assert {:ok, %{derived: 0, skipped: 30}} =
             LaneDetails.derive_missing(@me, on_progress: progress_recorder())

    assert progress_messages() == [{0, 30}, {25, 30}, {30, 30}]
  end

  test "analysis through the shell" do
    store!(fixture_match(1))
    store!(fixture_match(2))
    {:ok, _} = LaneDetails.derive_missing(@me)

    games = LaneDetails.lane_games(@me)
    names = LaneDetails.champion_names()

    assert [%{key: "Ahri", games: 2}] = LaneDetails.champions(games, names)
    assert [_, _] = LaneDetails.opponents(games, "Ahri", names)

    analysis = LaneDetails.analyze(games, champion: "Ahri", opponent: "Zed")
    assert analysis.games == 1
    assert analysis.deaths_total == 1
  end
end
