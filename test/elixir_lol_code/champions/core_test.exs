defmodule ElixirLolCode.Champions.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Champions.Core

  @names %{"Chogath" => "Cho'Gath", "MonkeyKing" => "Wukong", "Ahri" => "Ahri"}

  test "names_from_champion_json/1 maps ids to names and skips broken entries" do
    raw = %{
      "data" => %{
        "Chogath" => %{"id" => "Chogath", "name" => "Cho'Gath"},
        "Broken" => %{"id" => "Broken"},
        "Empty" => %{"id" => "Empty", "name" => ""}
      }
    }

    assert Core.names_from_champion_json(raw) == %{"Chogath" => "Cho'Gath"}
    assert Core.names_from_champion_json(%{"oops" => 1}) == %{}
    assert Core.names_from_champion_json(nil) == %{}
  end

  test "ids_by_key/1 maps numeric keys to ids and skips broken entries" do
    raw = %{
      "data" => %{
        "Ahri" => %{"id" => "Ahri", "key" => "103", "name" => "Ahri"},
        "MonkeyKing" => %{"id" => "MonkeyKing", "key" => "62", "name" => "Wukong"},
        "NoKey" => %{"id" => "NoKey", "name" => "No Key"},
        "IntKey" => %{"id" => "IntKey", "key" => 5}
      }
    }

    assert Core.ids_by_key(raw) == %{"103" => "Ahri", "62" => "MonkeyKing"}
    assert Core.ids_by_key(%{"oops" => 1}) == %{}
    assert Core.ids_by_key(nil) == %{}
  end

  test "id_for_key/2 accepts integer and string keys" do
    ids = %{"103" => "Ahri"}
    assert Core.id_for_key(ids, 103) == "Ahri"
    assert Core.id_for_key(ids, "103") == "Ahri"
    assert Core.id_for_key(ids, 1) == nil
    assert Core.id_for_key(ids, nil) == nil
  end

  test "display_name/2 prefers Data Dragon, else humanizes the id" do
    assert Core.display_name(@names, "MonkeyKing") == "Wukong"
    assert Core.display_name(@names, "Chogath") == "Cho'Gath"
    assert Core.display_name(@names, "AurelionSol") == "Aurelion Sol"
    assert Core.display_name(%{}, "XinZhao") == "Xin Zhao"
    assert Core.display_name(@names, nil) == nil
    assert Core.display_name(@names, "") == nil
  end

  test "select_options/2 pairs display names with ids, sorted by name" do
    assert Core.select_options(@names, ["MonkeyKing", "Chogath", "Ahri"]) ==
             [{"Ahri", "Ahri"}, {"Cho'Gath", "Chogath"}, {"Wukong", "MonkeyKing"}]
  end

  describe "canonical ids (Riot spelling vs. Data Dragon)" do
    @fiddle Map.put(@names, "Fiddlesticks", "Fiddlesticks")

    test "canonical_id/2 matches Data Dragon ids ignoring case" do
      assert Core.canonical_id(@fiddle, "FiddleSticks") == "Fiddlesticks"
      assert Core.canonical_id(@fiddle, "Fiddlesticks") == "Fiddlesticks"
      assert Core.canonical_id(@fiddle, "monkeyking") == "MonkeyKing"
      assert Core.canonical_id(@fiddle, "MonkeyKing") == "MonkeyKing"
      assert Core.canonical_id(@fiddle, "Unknown") == "Unknown"
      assert Core.canonical_id(@fiddle, nil) == nil
      assert Core.canonical_id(%{}, "FiddleSticks") == "Fiddlesticks"
    end

    test "canonical_id/1, spellings/1 and same?/2 work without names" do
      assert Core.canonical_id("FiddleSticks") == "Fiddlesticks"
      assert Core.canonical_id("MonkeyKing") == "MonkeyKing"
      assert Core.canonical_id(nil) == nil
      assert Core.spellings("FiddleSticks") == ["Fiddlesticks", "FiddleSticks"]
      assert Core.spellings("MonkeyKing") == ["MonkeyKing"]
      assert Core.same?("FiddleSticks", "Fiddlesticks")
      refute Core.same?("Fiddlesticks", nil)
      refute Core.same?(nil, nil)
    end

    test "display_name/2 and select_options/2 treat both spellings as one champion" do
      assert Core.display_name(@fiddle, "FiddleSticks") == "Fiddlesticks"
      assert Core.display_name(%{}, "FiddleSticks") == "Fiddlesticks"
      assert Core.display_name(@fiddle, "MonkeyKing") == "Wukong"

      assert Core.select_options(@fiddle, ["Fiddlesticks", "FiddleSticks", "MonkeyKing"]) ==
               [{"Fiddlesticks", "Fiddlesticks"}, {"Wukong", "MonkeyKing"}]
    end
  end

  describe "search" do
    @search_names %{
      "KhaZix" => "Kha'Zix",
      "Nunu" => "Nunu & Willump",
      "AurelionSol" => "Aurelion Sol",
      "Kassadin" => "Kassadin",
      "Katarina" => "Katarina",
      "Kayn" => "Kayn",
      "MonkeyKing" => "Wukong",
      "Fiddlesticks" => "Fiddlesticks",
      "Zed" => "Zed"
    }

    defp ids(results), do: Enum.map(results, & &1.id)

    test "search_ids/2 puts preferred ids first, then all champions by name, canonical and unique" do
      ids = Core.search_ids(@search_names, ["Zed", "FiddleSticks", nil, "Zed"])

      assert Enum.take(ids, 3) == ["Zed", "Fiddlesticks", "AurelionSol"]
      assert length(ids) == map_size(@search_names)
      assert List.last(ids) == "MonkeyKing"
    end

    test "empty query lists the first ids in their order with display names" do
      ids = Core.search_ids(@search_names, ["Zed", "Kayn"])

      assert [%{id: "Zed", name: "Zed"}, %{id: "Kayn", name: "Kayn"}, %{id: "AurelionSol"}] =
               Core.search(@search_names, ids, "", 3)

      assert length(Core.search(@search_names, ids, nil, 50)) == map_size(@search_names)
    end

    test "prefix before word start before substring, ties keep the given order" do
      ids = Core.search_ids(@search_names, ["Kayn"])

      # Präfix: Kayn (bevorzugt) vor Kassadin/Katarina/KhaZix (alphabetisch).
      assert ids(Core.search(@search_names, ids, "ka", 10)) == ~w(Kayn Kassadin Katarina)

      # Wortanfang „sol“ (Aurelion Sol), Teiltreffer „zix“ (Kha'Zix) nach Präfix „z…“.
      assert ids(Core.search(@search_names, ids, "sol", 10)) == ["AurelionSol"]
      assert ids(Core.search(@search_names, ids, "z", 10)) == ["Zed", "KhaZix"]
      assert ids(Core.search(@search_names, ids, "ass", 10)) == ["Kassadin"]
      assert Core.search(@search_names, ids, "xyz", 10) == []
      assert length(Core.search(@search_names, ids, "a", 2)) == 2
    end

    test "tolerates apostrophes, ampersands, case, accents and the Riot id" do
      ids = Core.search_ids(@search_names, [])

      assert ids(Core.search(@search_names, ids, "khaz", 5)) == ["KhaZix"]
      assert ids(Core.search(@search_names, ids, "Kha'Z", 5)) == ["KhaZix"]
      assert ids(Core.search(@search_names, ids, "nunu", 5)) == ["Nunu"]
      assert ids(Core.search(@search_names, ids, "nunu & w", 5)) == ["Nunu"]
      assert ids(Core.search(@search_names, ids, "willump", 5)) == ["Nunu"]
      assert ids(Core.search(@search_names, ids, "KÁTÄ", 5)) == ["Katarina"]
      assert ids(Core.search(@search_names, ids, "wukong", 5)) == ["MonkeyKing"]
      assert ids(Core.search(@search_names, ids, "monkey", 5)) == ["MonkeyKing"]
      assert ids(Core.search(@search_names, ["FiddleSticks"], "fiddle", 5)) == ["Fiddlesticks"]
    end

    test "search_key/1 keeps letters and digits only" do
      assert Core.search_key("Kha'Zix") == "khazix"
      assert Core.search_key("Nunu & Willump") == "nunuwillump"
      assert Core.search_key("Kai’Sä") == "kaisa"
      assert Core.search_key("Dr. Mundo") == "drmundo"
    end
  end
end
