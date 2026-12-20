defmodule ElixirLolCodeWeb.DDragonTest do
  use ExUnit.Case, async: true

  alias ElixirLolCodeWeb.DDragon

  test "champion_icon_url/2 uses the Data Dragon id for Riot spellings" do
    assert DDragon.champion_icon_url("16.24.1", "FiddleSticks") =~
             "/cdn/16.24.1/img/champion/Fiddlesticks.png"

    assert DDragon.champion_icon_url("16.24.1", "MonkeyKing") =~ "/img/champion/MonkeyKing.png"
    assert DDragon.champion_icon_url("16.24.1", nil) == nil
  end
end
