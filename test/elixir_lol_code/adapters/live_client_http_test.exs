defmodule ElixirLolCode.Adapters.LiveClientHttpTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Adapters.{LiveClientFake, LiveClientHttp}

  setup do
    Req.Test.stub(LiveClientHttp, fn conn ->
      assert conn.scheme == :https
      assert conn.host == "127.0.0.1"
      assert conn.port == 2999
      assert conn.method == "GET"
      assert conn.request_path == "/liveclientdata/allgamedata"
      Req.Test.json(conn, LiveClientFake.fixture())
    end)

    :ok
  end

  use ElixirLolCode.LiveClientContract, adapter: LiveClientHttp

  test "404 means not in game" do
    Req.Test.stub(LiveClientHttp, &Plug.Conn.send_resp(&1, 404, "not found"))
    assert LiveClientHttp.all_game_data() == {:error, :not_in_game}
  end

  test "refused connection and timeout mean not in game" do
    Req.Test.stub(LiveClientHttp, &Req.Test.transport_error(&1, :econnrefused))
    assert LiveClientHttp.all_game_data() == {:error, :not_in_game}

    Req.Test.stub(LiveClientHttp, &Req.Test.transport_error(&1, :timeout))
    assert LiveClientHttp.all_game_data() == {:error, :not_in_game}
  end

  test "other statuses and transport errors are mapped, no retry" do
    {:ok, calls} = Agent.start_link(fn -> 0 end)

    Req.Test.stub(LiveClientHttp, fn conn ->
      Agent.update(calls, &(&1 + 1))
      Plug.Conn.send_resp(conn, 503, "")
    end)

    assert LiveClientHttp.all_game_data() == {:error, {:http_error, 503}}
    assert Agent.get(calls, & &1) == 1

    Req.Test.stub(LiveClientHttp, &Req.Test.transport_error(&1, :econnreset))
    assert LiveClientHttp.all_game_data() == {:error, {:transport_error, :econnreset}}
  end

  test "a non-JSON body is an error" do
    Req.Test.stub(LiveClientHttp, &Plug.Conn.send_resp(&1, 200, "loading"))
    assert LiveClientHttp.all_game_data() == {:error, {:http_error, 200}}
  end
end
