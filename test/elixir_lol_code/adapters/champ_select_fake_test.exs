defmodule ElixirLolCode.Adapters.ChampSelectFakeTest do
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.ChampSelectFake

  setup do
    ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})
    on_exit(&ChampSelectFake.reset/0)
  end

  use ElixirLolCode.ChampSelectContract, adapter: ChampSelectFake

  test "default after reset: client not running" do
    ChampSelectFake.reset()
    assert ChampSelectFake.session() == {:error, :client_not_running}
  end
end
