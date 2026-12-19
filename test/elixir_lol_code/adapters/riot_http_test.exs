defmodule ElixirLolCode.Adapters.RiotHttpTest do
  # Global app env is modified -> not async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.RiotHttp

  @api_key "RGAPI-test-key"

  setup do
    old_key = Application.get_env(:elixir_lol_code, :riot_api_key)
    old_opts = Application.get_env(:elixir_lol_code, RiotHttp)

    Application.put_env(:elixir_lol_code, :riot_api_key, @api_key)
    put_req_options(plug: {Req.Test, RiotHttp}, retry: false)

    on_exit(fn ->
      restore(:riot_api_key, old_key)
      restore(RiotHttp, old_opts)
    end)

    :ok
  end

  defp put_req_options(opts),
    do: Application.put_env(:elixir_lol_code, RiotHttp, req_options: opts)

  defp restore(key, nil), do: Application.delete_env(:elixir_lol_code, key)
  defp restore(key, value), do: Application.put_env(:elixir_lol_code, key, value)

  defp status(conn, code), do: Plug.Conn.send_resp(conn, code, "")

  describe "endpoints" do
    test "account_by_riot_id encodes path segments and sends the token" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "europe.api.riotgames.com"
        assert conn.scheme == :https
        assert conn.method == "GET"

        assert conn.request_path ==
                 "/riot/account/v1/accounts/by-riot-id/Faker%20%C3%A9%2F1/EUW%23"

        assert Plug.Conn.get_req_header(conn, "x-riot-token") == [@api_key]
        Req.Test.json(conn, %{"puuid" => "p1", "gameName" => "Faker é/1", "tagLine" => "EUW#"})
      end)

      assert {:ok, %{"puuid" => "p1", "gameName" => "Faker é/1"}} =
               RiotHttp.account_by_riot_id("Faker é/1", "EUW#", "europe")
    end

    test "summoner_by_puuid uses the platform host" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "euw1.api.riotgames.com"
        assert conn.request_path == "/lol/summoner/v4/summoners/by-puuid/abc-123"
        Req.Test.json(conn, %{"summonerLevel" => 42})
      end)

      assert {:ok, %{"summonerLevel" => 42}} = RiotHttp.summoner_by_puuid("abc-123", "euw1")
    end

    test "league_entries_by_puuid returns a list" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "kr.api.riotgames.com"
        assert conn.request_path == "/lol/league/v4/entries/by-puuid/abc"
        Req.Test.json(conn, [%{"queueType" => "RANKED_SOLO_5x5"}])
      end)

      assert {:ok, [%{"queueType" => "RANKED_SOLO_5x5"}]} =
               RiotHttp.league_entries_by_puuid("abc", "kr")
    end

    test "league_entries_by_tier pages through one division of the solo queue" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "euw1.api.riotgames.com"
        assert conn.request_path == "/lol/league/v4/entries/RANKED_SOLO_5x5/SILVER/IV"
        assert URI.decode_query(conn.query_string) == %{"page" => "3"}
        Req.Test.json(conn, [%{"puuid" => "p1", "tier" => "SILVER", "rank" => "IV"}])
      end)

      assert {:ok, [%{"puuid" => "p1", "rank" => "IV"}]} =
               RiotHttp.league_entries_by_tier("euw1", "SILVER", "IV", 3)
    end

    test "match_ids_by_puuid sends start and count" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "americas.api.riotgames.com"
        assert conn.request_path == "/lol/match/v5/matches/by-puuid/abc/ids"
        assert URI.decode_query(conn.query_string) == %{"start" => "0", "count" => "5"}
        Req.Test.json(conn, ["NA1_1", "NA1_2"])
      end)

      assert {:ok, ["NA1_1", "NA1_2"]} = RiotHttp.match_ids_by_puuid("abc", "americas", 5)
    end

    test "match_ids_page sends start, count, queue and startTime" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "europe.api.riotgames.com"
        assert conn.request_path == "/lol/match/v5/matches/by-puuid/abc/ids"

        assert URI.decode_query(conn.query_string) == %{
                 "start" => "100",
                 "count" => "100",
                 "queue" => "420",
                 "startTime" => "1700000000"
               }

        Req.Test.json(conn, ["EUW1_1"])
      end)

      assert {:ok, ["EUW1_1"]} =
               RiotHttp.match_ids_page("abc", "europe", %{
                 start: 100,
                 count: 100,
                 queue: 420,
                 start_time: 1_700_000_000
               })
    end

    test "match_ids_page omits nil params" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert URI.decode_query(conn.query_string) == %{"start" => "0", "count" => "20"}
        Req.Test.json(conn, [])
      end)

      assert {:ok, []} =
               RiotHttp.match_ids_page("abc", "europe", %{
                 start: 0,
                 count: 20,
                 queue: nil,
                 start_time: nil
               })
    end

    test "timeline fetches the match timeline" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "europe.api.riotgames.com"
        assert conn.request_path == "/lol/match/v5/matches/EUW1_123/timeline"
        Req.Test.json(conn, %{"info" => %{"frames" => []}})
      end)

      assert {:ok, %{"info" => %{"frames" => []}}} = RiotHttp.timeline("EUW1_123", "europe")
    end

    test "timeline maps 404" do
      Req.Test.expect(RiotHttp, &status(&1, 404))
      assert {:error, :not_found} = RiotHttp.timeline("EUW1_123", "europe")
    end

    test "active_game uses the spectator-v5 endpoint on the platform host" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "euw1.api.riotgames.com"
        assert conn.request_path == "/lol/spectator/v5/active-games/by-summoner/abc-123"
        assert Plug.Conn.get_req_header(conn, "x-riot-token") == [@api_key]
        Req.Test.json(conn, %{"gameId" => 1, "participants" => []})
      end)

      assert {:ok, %{"gameId" => 1}} = RiotHttp.active_game("abc-123", "euw1")
    end

    test "active_game maps 404 (not in game) to :not_found" do
      Req.Test.expect(RiotHttp, &status(&1, 404))
      assert {:error, :not_found} = RiotHttp.active_game("abc-123", "euw1")
    end

    test "champion_masteries_top sends count to the platform host" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "kr.api.riotgames.com"

        assert conn.request_path ==
                 "/lol/champion-mastery/v4/champion-masteries/by-puuid/abc-123/top"

        assert conn.query_string == "count=3"
        Req.Test.json(conn, [%{"championId" => 103, "championPoints" => 1000}])
      end)

      assert {:ok, [%{"championId" => 103}]} = RiotHttp.champion_masteries_top("abc-123", "kr", 3)
    end

    test "champion_mastery_by_champion asks the platform host for one champion" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "euw1.api.riotgames.com"

        assert conn.request_path ==
                 "/lol/champion-mastery/v4/champion-masteries/by-puuid/abc-123/by-champion/238"

        assert conn.query_string == ""
        Req.Test.json(conn, %{"championId" => 238, "championPoints" => 312_000})
      end)

      assert {:ok, %{"championId" => 238, "championPoints" => 312_000}} =
               RiotHttp.champion_mastery_by_champion("abc-123", "euw1", 238)
    end

    test "champion_mastery_by_champion maps 404 (never played) to :not_found" do
      Req.Test.expect(RiotHttp, &status(&1, 404))
      assert {:error, :not_found} = RiotHttp.champion_mastery_by_champion("abc", "euw1", 238)
    end

    test "match fetches a single match" do
      Req.Test.expect(RiotHttp, fn conn ->
        assert conn.host == "europe.api.riotgames.com"
        assert conn.request_path == "/lol/match/v5/matches/EUW1_123"
        Req.Test.json(conn, %{"metadata" => %{"matchId" => "EUW1_123"}})
      end)

      assert {:ok, %{"metadata" => %{"matchId" => "EUW1_123"}}} =
               RiotHttp.match("EUW1_123", "europe")
    end
  end

  describe "api key" do
    for key <- [nil, ""] do
      test "returns :unauthorized without a request when key is #{inspect(key)}" do
        Application.put_env(:elixir_lol_code, :riot_api_key, unquote(key))
        test_pid = self()

        Req.Test.stub(RiotHttp, fn conn ->
          send(test_pid, :request_made)
          Req.Test.json(conn, %{})
        end)

        assert {:error, :unauthorized} = RiotHttp.match("EUW1_1", "europe")
        refute_received :request_made
      end
    end
  end

  describe "error mapping" do
    for {code, expected} <- [
          {401, :unauthorized},
          {403, :forbidden},
          {404, :not_found},
          {429, :rate_limited},
          {400, {:http_error, 400}},
          {500, {:http_error, 500}},
          {503, {:http_error, 503}}
        ] do
      test "status #{code} -> #{inspect(expected)}" do
        Req.Test.expect(RiotHttp, &status(&1, unquote(code)))
        assert {:error, unquote(Macro.escape(expected))} = RiotHttp.summoner_by_puuid("p", "euw1")
      end
    end

    test "transport errors are wrapped" do
      Req.Test.expect(RiotHttp, &Req.Test.transport_error(&1, :econnrefused))

      assert {:error, {:transport_error, :econnrefused}} =
               RiotHttp.summoner_by_puuid("p", "euw1")
    end
  end

  describe "retries" do
    setup do
      # Default retry behaviour of the adapter, quiet logs.
      put_req_options(plug: {Req.Test, RiotHttp}, retry_log_level: false)
      :ok
    end

    test "retries 429 at most twice honoring retry-after" do
      Req.Test.expect(RiotHttp, 3, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("retry-after", "0")
        |> status(429)
      end)

      assert {:error, :rate_limited} = RiotHttp.summoner_by_puuid("p", "euw1")
      Req.Test.verify!(RiotHttp)
    end

    test "succeeds after a transient 503" do
      Req.Test.expect(RiotHttp, fn conn ->
        conn |> Plug.Conn.put_resp_header("retry-after", "0") |> status(503)
      end)

      Req.Test.expect(RiotHttp, &Req.Test.json(&1, %{"ok" => true}))

      assert {:ok, %{"ok" => true}} = RiotHttp.summoner_by_puuid("p", "euw1")
      Req.Test.verify!(RiotHttp)
    end

    test "does not retry 404" do
      Req.Test.expect(RiotHttp, &status(&1, 404))
      assert {:error, :not_found} = RiotHttp.summoner_by_puuid("p", "euw1")
    end
  end
end
