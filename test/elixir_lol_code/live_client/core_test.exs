defmodule ElixirLolCode.LiveClient.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Adapters.LiveClientFake
  alias ElixirLolCode.LiveClient.{Core, Player, Snapshot}

  defp raw, do: LiveClientFake.fixture()

  describe "snapshot/2 with the fixture" do
    setup do
      {:ok, snapshot} = Core.snapshot(raw())
      %{snapshot: snapshot}
    end

    test "game data and the active player", %{snapshot: s} do
      assert s.game_time == 1534.7
      assert s.game_mode == "CLASSIC"
      assert s.active_riot_id == "Faker Fan#EUW"
      assert s.current_gold == 1300
      assert s.level == 13

      assert %Player{
               riot_id: "Faker Fan#EUW",
               game_name: "Faker Fan",
               tag_line: "EUW",
               champion_name: "Ahri",
               champion_id: "Ahri",
               team: :order,
               position: "MIDDLE",
               level: 13,
               items: [6655, 3020, 4645, 1058, 3340],
               kills: 7,
               deaths: 2,
               assists: 5,
               creep_score: 182,
               ward_score: 14.2,
               dead?: false
             } = s.me
    end

    test "splits allies and enemies relative to me", %{snapshot: s} do
      assert length(s.allies) == 4
      assert Enum.all?(s.allies, &(&1.team == :order))
      refute s.me in s.allies
      assert Enum.map(s.enemies, & &1.champion_id) == ~w(Zed MonkeyKing Chogath Lux Naafiri)

      wukong = Enum.find(s.enemies, &(&1.champion_id == "MonkeyKing"))
      assert wukong.champion_name == "Wukong"
      assert wukong.dead?
      assert wukong.items == [3072, 3340]
    end
  end

  test "me on the red side flips allies and enemies" do
    raw = put_in(raw(), ["activePlayer", "riotId"], "Enemy Mid#EUW")
    {:ok, s} = Core.snapshot(raw)

    assert s.me.champion_id == "Zed"
    assert Enum.all?(s.allies, &(&1.team == :chaos))
    assert length(s.enemies) == 5
  end

  test "older clients: summonerName only, champion id from the names map" do
    raw =
      raw()
      |> Map.update!("activePlayer", &Map.drop(&1, ["riotId", "riotIdGameName", "riotIdTagLine"]))
      |> Map.update!("allPlayers", fn players ->
        Enum.map(players, fn p ->
          p
          |> Map.drop(["riotId", "riotIdGameName", "riotIdTagLine", "rawChampionName"])
          |> Map.update!("summonerName", &hd(String.split(&1, "#")))
        end)
      end)
      |> put_in(["activePlayer", "summonerName"], "faker fan")

    {:ok, s} = Core.snapshot(raw, %{"MonkeyKing" => "Wukong", "Ahri" => "Ahri"})

    assert s.me.riot_id == "Faker Fan"
    assert s.me.game_name == "Faker Fan"
    assert s.me.tag_line == nil
    assert s.me.champion_id == "Ahri"
    assert Enum.find(s.enemies, &(&1.champion_name == "Wukong")).champion_id == "MonkeyKing"
    assert Enum.find(s.enemies, &(&1.champion_name == "Zed")).champion_id == nil
  end

  test "spectator / unknown active player: no me, no teams" do
    raw = put_in(raw(), ["activePlayer"], %{"currentGold" => 0})

    assert {:ok, %Snapshot{me: nil, active_riot_id: nil, allies: [], enemies: []}} =
             Core.snapshot(raw)
  end

  test "tolerates broken entries and rejects garbage" do
    raw =
      raw()
      |> Map.put("allPlayers", [
        %{"riotId" => "Faker Fan#EUW", "team" => "ORDER", "items" => [%{"itemID" => 0}, nil]},
        "junk"
      ])
      |> Map.delete("gameData")

    assert {:ok, %Snapshot{me: %Player{items: [], level: 0, champion_id: nil}, game_time: +0.0}} =
             Core.snapshot(raw)

    assert Core.snapshot(nil) == {:error, :invalid_game_data}
    assert Core.snapshot(%{"allPlayers" => "x"}) == {:error, :invalid_game_data}
  end

  describe "belongs_to?/2" do
    test "compares Riot IDs case-insensitively" do
      {:ok, s} = Core.snapshot(raw())
      assert Core.belongs_to?(s, "Faker Fan#EUW")
      assert Core.belongs_to?(s, " faker fan#euw ")
      refute Core.belongs_to?(s, "Faker Fan#NA1")
      refute Core.belongs_to?(s, "Someone#EUW")
    end

    test "without a tag only the name counts; without an active player never" do
      assert Core.belongs_to?(%Snapshot{active_riot_id: "Faker Fan"}, "Faker Fan#EUW")
      refute Core.belongs_to?(%Snapshot{active_riot_id: "Other"}, "Faker Fan#EUW")
      refute Core.belongs_to?(%Snapshot{active_riot_id: nil}, "Faker Fan#EUW")
    end
  end
end
