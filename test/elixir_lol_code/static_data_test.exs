defmodule ElixirLolCode.StaticDataTest do
  # Globaler :persistent_term-Cache → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.DDragonHttp
  alias ElixirLolCode.StaticData

  setup do
    StaticData.clear_cache()
    on_exit(&StaticData.clear_cache/0)
  end

  test "loads items, runes and summoner spells via the GameData port" do
    assert %{3157 => %{finished: true}} = StaticData.items("16.24.1")
    assert %{8112 => %{name: "Elektrokution"}} = StaticData.runes("16.24.1")
    assert %{4 => %{name: "Blitz"}} = StaticData.summoner_spells("16.24.1")
    assert StaticData.items("16.24.1") == StaticData.items("16.24.1")
    assert %{"Ahri" => %{tags: ["Mage", "Assassin"], magic: 8}} = StaticData.champions("16.24.1")
  end

  test "returns empty maps when Data Dragon fails" do
    assert StaticData.items("0.0.0") == %{}
    assert StaticData.runes("0.0.0") == %{}
    assert StaticData.summoner_spells("0.0.0") == %{}
    assert StaticData.champions("0.0.0") == %{}
  end

  describe "DDragonHttp adapter" do
    test "fetches the German item, rune and summoner files" do
      Req.Test.stub(DDragonHttp, fn conn ->
        case conn.request_path do
          "/cdn/16.24.1/data/de_DE/item.json" -> Req.Test.json(conn, %{"data" => %{}})
          "/cdn/16.24.1/data/de_DE/runesReforged.json" -> Req.Test.json(conn, [%{"id" => 8100}])
          "/cdn/16.24.1/data/de_DE/summoner.json" -> Req.Test.json(conn, %{"data" => %{}})
        end
      end)

      assert {:ok, %{"data" => %{}}} = DDragonHttp.items("16.24.1")
      assert {:ok, [%{"id" => 8100}]} = DDragonHttp.runes("16.24.1")
      assert {:ok, %{"data" => %{}}} = DDragonHttp.summoner_spells("16.24.1")
    end

    test "maps errors and unexpected bodies" do
      Req.Test.stub(DDragonHttp, &Plug.Conn.send_resp(&1, 404, ""))
      assert DDragonHttp.items("99.1.1") == {:error, :not_found}

      Req.Test.stub(DDragonHttp, &Plug.Conn.send_resp(&1, 503, ""))
      assert DDragonHttp.runes("99.1.1") == {:error, {:http_error, 503}}

      # runesReforged.json ist eine Liste – ein Objekt ist ungültig
      Req.Test.stub(DDragonHttp, &Req.Test.json(&1, %{"data" => %{}}))
      assert DDragonHttp.runes("99.1.1") == {:error, {:http_error, 200}}
    end
  end
end
