defmodule ElixirLolCode.Adapters.ChampSelectHttpTest do
  # Der Vertragstest liest den Lockfile-Pfad aus der Application-Env → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.{ChampSelectFake, ChampSelectHttp}

  @password "s3cr3t-Pa55word"

  setup %{tmp_dir: dir} do
    path = Path.join(dir, "lockfile")
    File.write!(path, "LeagueClient:4242:54321:#{@password}:https")

    previous = Application.get_env(:elixir_lol_code, ChampSelectHttp)

    Application.put_env(
      :elixir_lol_code,
      ChampSelectHttp,
      Keyword.put(previous, :lockfile_path, path)
    )

    on_exit(fn -> Application.put_env(:elixir_lol_code, ChampSelectHttp, previous) end)

    Req.Test.stub(ChampSelectHttp, fn conn ->
      assert conn.scheme == :https
      assert conn.host == "127.0.0.1"
      assert conn.port == 54_321
      assert conn.method == "GET"
      assert conn.request_path == "/lol-champ-select/v1/session"

      assert Plug.Conn.get_req_header(conn, "authorization") ==
               ["Basic " <> Base.encode64("riot:" <> @password)]

      Req.Test.json(conn, ChampSelectFake.fixture())
    end)

    {:ok, path: path}
  end

  @moduletag :tmp_dir

  use ElixirLolCode.ChampSelectContract, adapter: ChampSelectHttp

  describe "parse_lockfile/1" do
    test "reads port, password and protocol" do
      assert ChampSelectHttp.parse_lockfile("LeagueClient:4242:54321:abc:https\r\n") ==
               {:ok, %{port: 54_321, password: "abc", protocol: "https"}}
    end

    test "rejects broken lockfiles" do
      for contents <- [
            "",
            "LeagueClient:4242:54321",
            "a:b:port:pw:https",
            "a:1:99999:pw:https",
            "a:1:2::https"
          ] do
        assert ChampSelectHttp.parse_lockfile(contents) == {:error, :invalid_lockfile}
      end
    end
  end

  test "missing lockfile means the client is not running", %{tmp_dir: dir} do
    assert ChampSelectHttp.session(lockfile_path: Path.join(dir, "nope")) ==
             {:error, :client_not_running}
  end

  test "broken lockfile", %{path: path} do
    File.write!(path, "garbage")
    assert ChampSelectHttp.session(lockfile_path: path) == {:error, :invalid_lockfile}
  end

  test "404 means not in champ select", %{path: path} do
    Req.Test.stub(ChampSelectHttp, fn conn ->
      conn
      |> Plug.Conn.put_status(404)
      |> Req.Test.json(%{"errorCode" => "RPC_ERROR", "message" => "No active delegate"})
    end)

    assert ChampSelectHttp.session(lockfile_path: path) == {:error, :not_in_champ_select}
  end

  test "refused connection and timeout mean the client is not running", %{path: path} do
    Req.Test.stub(ChampSelectHttp, &Req.Test.transport_error(&1, :econnrefused))
    assert ChampSelectHttp.session(lockfile_path: path) == {:error, :client_not_running}

    Req.Test.stub(ChampSelectHttp, &Req.Test.transport_error(&1, :timeout))
    assert ChampSelectHttp.session(lockfile_path: path) == {:error, :client_not_running}
  end

  test "other statuses and transport errors are mapped without the password, no retry",
       %{path: path} do
    {:ok, calls} = Agent.start_link(fn -> 0 end)

    Req.Test.stub(ChampSelectHttp, fn conn ->
      Agent.update(calls, &(&1 + 1))
      Plug.Conn.send_resp(conn, 401, "")
    end)

    assert ChampSelectHttp.session(lockfile_path: path) == {:error, {:http_error, 401}}
    assert Agent.get(calls, & &1) == 1

    Req.Test.stub(ChampSelectHttp, &Req.Test.transport_error(&1, :econnreset))
    result = ChampSelectHttp.session(lockfile_path: path)
    assert result == {:error, {:transport_error, :econnreset}}
    refute inspect(result) =~ @password
  end

  test "a non-JSON body is an error", %{path: path} do
    Req.Test.stub(ChampSelectHttp, &Plug.Conn.send_resp(&1, 200, "loading"))
    assert ChampSelectHttp.session(lockfile_path: path) == {:error, {:http_error, 200}}
  end
end
