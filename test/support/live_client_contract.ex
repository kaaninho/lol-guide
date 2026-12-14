defmodule ElixirLolCode.LiveClientContract do
  @moduledoc """
  Gemeinsame Vertragstests für `ElixirLolCode.Ports.LiveClient`-Adapter.

      use ElixirLolCode.LiveClientContract, adapter: ElixirLolCode.Adapters.LiveClientFake

  Das nutzende Modul sorgt dafür, dass der Adapter die Fixture
  `fixtures/live_client/allgamedata.json` liefert (Fake: Standard, HTTP: `Req.Test`-Stub).
  """

  defmacro __using__(opts) do
    quote do
      @adapter unquote(Keyword.fetch!(opts, :adapter))

      test "all_game_data/0 returns the raw allgamedata map (contract)" do
        assert {:ok, %{"activePlayer" => active, "allPlayers" => players, "gameData" => game}} =
                 @adapter.all_game_data()

        assert is_number(active["currentGold"])
        assert length(players) == 10
        assert Enum.all?(players, &(&1["team"] in ["ORDER", "CHAOS"]))
        assert Enum.all?(players, &is_list(&1["items"]))
        assert is_number(game["gameTime"])

        assert {:ok, %ElixirLolCode.LiveClient.Snapshot{me: %{}}} =
                 ElixirLolCode.LiveClient.Core.snapshot(elem(@adapter.all_game_data(), 1))
      end
    end
  end
end
