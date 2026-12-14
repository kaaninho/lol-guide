defmodule ElixirLolCode.ChampionsTest do
  # Globaler :persistent_term-Cache → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.DDragonHttp
  alias ElixirLolCode.Champions

  setup do
    Champions.clear_cache()
    on_exit(&Champions.clear_cache/0)
  end

  test "names/1 loads via the GameData port and caches the result" do
    assert %{"MonkeyKing" => "Wukong", "Chogath" => "Cho'Gath"} = Champions.names("16.24.1")
    assert Champions.names("16.24.1") == Champions.names("16.24.1")
  end

  test "ids_by_key/1 maps numeric keys to ids from the same cached champion.json" do
    assert %{"103" => "Ahri", "62" => "MonkeyKing"} = Champions.ids_by_key("16.24.1")
    assert Champions.id_for_key(Champions.ids_by_key("16.24.1"), 31) == "Chogath"
    assert Champions.ids_by_key("0.0.0") == %{}
  end

  test "names/1 returns an empty map when Data Dragon fails" do
    assert Champions.names("0.0.0") == %{}
    assert Champions.display_name(Champions.names("0.0.0"), "AurelionSol") == "Aurelion Sol"
  end

  describe "DDragonHttp adapter" do
    test "fetches the German champion.json" do
      Req.Test.stub(DDragonHttp, fn conn ->
        assert conn.request_path == "/cdn/16.24.1/data/de_DE/champion.json"
        Req.Test.json(conn, %{"data" => %{"Ahri" => %{"id" => "Ahri", "name" => "Ahri"}}})
      end)

      assert {:ok, %{"data" => %{"Ahri" => _}}} = DDragonHttp.champions("16.24.1")
    end

    test "maps 404 and other statuses to port errors" do
      Req.Test.stub(DDragonHttp, &Plug.Conn.send_resp(&1, 404, ""))
      assert DDragonHttp.champions("99.1.1") == {:error, :not_found}

      Req.Test.stub(DDragonHttp, &Plug.Conn.send_resp(&1, 500, ""))
      assert DDragonHttp.champions("99.1.1") == {:error, {:http_error, 500}}
    end
  end
end
