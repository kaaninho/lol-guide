defmodule ElixirLolCode.StaticData.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Adapters.GameDataFake
  alias ElixirLolCode.StaticData.Core

  describe "finished_item?/1" do
    defp item(attrs) do
      Map.merge(
        %{
          "name" => "X",
          "into" => [],
          "tags" => [],
          "gold" => %{"total" => 3000, "purchasable" => true},
          "maps" => %{"11" => true}
        },
        attrs
      )
    end

    test "legendary items without upgrades are finished" do
      assert Core.finished_item?(item(%{}))
      assert Core.finished_item?(item(%{"gold" => %{"total" => 2000}}))
      assert Core.finished_item?(Map.delete(item(%{}), "into"))
    end

    test "components, cheap items and special items are not finished" do
      refute Core.finished_item?(item(%{"into" => ["3089"]}))
      refute Core.finished_item?(item(%{"gold" => %{"total" => 1999, "purchasable" => true}}))
      refute Core.finished_item?(item(%{"gold" => %{"total" => 3000, "purchasable" => false}}))
      refute Core.finished_item?(item(%{"inStore" => false}))
      refute Core.finished_item?(item(%{"maps" => %{"11" => false}}))
      refute Core.finished_item?(item(%{"tags" => ["Consumable"]}))
      refute Core.finished_item?(item(%{"tags" => ["Trinket"]}))
      refute Core.finished_item?(item(%{"requiredAlly" => "Ornn"}))
      refute Core.finished_item?(item(%{"requiredChampion" => "Gangplank"}))
      refute Core.finished_item?(nil)
    end
  end

  test "items_from_item_json/1 uses integer ids and marks finished items" do
    {:ok, raw} = GameDataFake.items("16.24.1")
    items = Core.items_from_item_json(raw)

    assert %{name: "Zhonyas Stundenglas", image: "3157.png", gold: 3250, finished: true} =
             items[3157]

    refute items[3020].finished
    refute items[1058].finished
    refute items[3363].finished
    refute items[3870].finished
    assert Core.items_from_item_json(%{"data" => %{"abc" => %{"name" => "x"}}}) == %{}
    assert Core.items_from_item_json(nil) == %{}
  end

  test "items_from_item_json/1 keeps the recipe tree, base price and tags" do
    {:ok, raw} = GameDataFake.items("16.24.1")
    items = Core.items_from_item_json(raw)

    assert %{gold: 3600, base: 1550, from: [1058, 1026], into: [], tags: ["SpellDamage"]} =
             items[3089]

    assert items[1058].into == [3089, 4645]
    assert items[1058].from == []
    assert "LifeSteal" in items[3072].tags
    assert items[3157].stats == %{"FlatMagicDamageMod" => 105, "FlatArmorMod" => 50}
    assert items[1052].stats == %{}

    # ohne gold.base: Kombinationspreis = Gesamtpreis; kaputte IDs werden ignoriert
    assert %{1 => %{base: 300, from: [5], into: [], tags: [], stats: %{"FlatArmorMod" => 15}}} =
             Core.items_from_item_json(%{
               "data" => %{
                 "1" => %{
                   "name" => "X",
                   "gold" => %{"total" => 300},
                   "from" => ["5", "x"],
                   "stats" => %{"FlatArmorMod" => 15, "FlatCritChanceMod" => 0, "x" => "y"}
                 }
               }
             })
  end

  test "champions_from_json/1 reads tags and Riot's attack/magic ratings" do
    {:ok, raw} = GameDataFake.champions("16.24.1")
    champions = Core.champions_from_json(raw)

    assert champions["Zed"] == %{
             name: "Zed",
             tags: ["Assassin"],
             attack: 9,
             magic: 1,
             defense: 2
           }

    assert %{name: "Wukong", tags: ["Fighter", "Tank"]} = champions["MonkeyKing"]

    assert Core.champions_from_json(%{"data" => %{"X" => %{"id" => "X", "name" => "X"}}}) ==
             %{"X" => %{name: "X", tags: [], attack: 0, magic: 0, defense: 0}}

    assert Core.champions_from_json(nil) == %{}
  end

  test "runes_from_json/1 contains styles and runes" do
    {:ok, raw} = GameDataFake.runes("16.24.1")
    runes = Core.runes_from_json(raw)

    assert %{name: "Herrschaft", icon: "perk-images/Styles/7200_Domination.png"} = runes[8100]
    assert %{name: "Elektrokution"} = runes[8112]
    assert Core.runes_from_json([%{"id" => "bad"}, :x]) == %{}
    assert Core.runes_from_json(%{}) == %{}
  end

  test "spells_from_json/1 is keyed by the numeric key" do
    {:ok, raw} = GameDataFake.summoner_spells("16.24.1")
    spells = Core.spells_from_json(raw)

    assert spells[4] == %{name: "Blitz", image: "SummonerFlash.png"}
    assert spells[14].name == "Entzünden"
    assert Core.spells_from_json(:x) == %{}
  end
end
