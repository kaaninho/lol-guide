defmodule ElixirLolCode.LiveGame.OpponentTest do
  # Globaler MatchStoreMemory → nicht async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias ElixirLolCode.Adapters.{MatchStoreMemory, MetaStoreMemory, RiotFake}
  alias ElixirLolCode.LiveGame.{Opponent, OpponentProfile, Participant}
  alias ElixirLolCode.{Meta, MetaFixtures}
  alias ElixirLolCode.Meta.ChampionView

  setup do
    MatchStoreMemory.reset()
    MetaStoreMemory.reset()
    Meta.clear_cache()

    on_exit(fn ->
      MetaStoreMemory.reset()
      Meta.clear_cache()
    end)
  end

  defp zed(attrs \\ []) do
    struct!(
      %Participant{
        puuid: "PUUID-RANK-BROKEN",
        team_id: 200,
        game_name: "Enemy Mid",
        tag_line: "EUW",
        champion_key: 238,
        champion_id: "Zed",
        champion_name: "Zed",
        rank_status: :error
      },
      attrs
    )
  end

  test "fetch/2 combines mastery on the champion and the last ranked games" do
    assert {:ok, %OpponentProfile{} = p} = Opponent.fetch(zed(), "euw1")

    assert p.mastery_status == :ok
    assert {p.mastery_level, p.mastery_points} == {5, 31_050}
    assert p.games == 6
    assert p.missing_games == 0
    assert {p.champion_games, p.champion_wins} == {6, 5}
    assert p.streak == {:win, 5}
    assert p.main_role == "MIDDLE"
    assert p.rank_status == :error
    assert Enum.map(p.labels, & &1.text) == ["One-Trick", "Siegesserie 5"]
    assert p.summary == "Spielt fast nur Zed (6 der letzten 6 Spiele) – nicht unterschätzen."
    assert p.meta == nil
  end

  test "fetch/2 adds the champion's meta strength in the expected role" do
    # 999 + 1 Increment = 1.000 gezählte Spiele
    MetaFixtures.fill_summary(999)

    MetaFixtures.ingest_rows([
      MetaFixtures.champion_stat("Zed", "MIDDLE", 120, 66),
      MetaFixtures.champion_stat("Zed", "TOP", 300, 140)
    ])

    assert {:ok, %OpponentProfile{expected_role: "MIDDLE", meta: meta}} =
             Opponent.fetch(zed(), "euw1")

    assert %ChampionView{role: "MIDDLE", games: 120, win_rate: 55.0, strength: :strong} = meta
    assert meta.pick_rate == 12.0
  end

  test "uses stored matches instead of loading them again" do
    {:ok, raw} = RiotFake.match("EUW1_7100000001", "europe")

    # gespeicherte Fassung weicht ab (Niederlage) → Steckbrief muss sie verwenden
    lost =
      update_in(raw, ["info", "participants"], fn ps ->
        Enum.map(ps, &Map.put(&1, "win", &1["teamId"] != 200))
      end)

    :ok = MatchStoreMemory.store_match("EUW1_7100000001", lost, nil, [])

    assert {:ok, p} = Opponent.fetch(zed(), "euw1")
    assert p.games == 6
    assert p.streak == {:loss, 1}
  end

  test "never played champion has zero mastery" do
    assert {:ok, p} = Opponent.fetch(zed(champion_key: 1, champion_id: "Annie"), "euw1")
    assert {p.mastery_status, p.mastery_points, p.champion_games} == {:ok, 0, 0}
    assert Enum.map(p.labels, & &1.key) == [:first_time, :win_streak]
  end

  test "errors: match ids, missing puuid and platform" do
    broken = zed(puuid: "PUUID-MASTERY-BROKEN")

    {result, log} = with_log(fn -> Opponent.fetch(broken, "euw1") end)
    assert result == {:error, :rate_limited}
    assert log =~ "Opponent mastery lookup for PUUID-MASTERY-BROKEN failed"

    assert Opponent.fetch(zed(puuid: nil), "euw1") == {:error, :no_puuid}
    assert Opponent.fetch(zed(), "xx1") == {:error, :invalid_platform}
  end
end
