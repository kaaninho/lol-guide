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
end
