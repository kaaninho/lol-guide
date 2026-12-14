defmodule ElixirLolCode.Adapters.LiveClientFakeTest do
  # Globale Application-Env → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.LiveClientFake

  setup do
    LiveClientFake.reset()
    on_exit(&LiveClientFake.reset/0)
  end

  use ElixirLolCode.LiveClientContract, adapter: LiveClientFake

  test "put_response/1 overrides the answer until reset" do
    LiveClientFake.put_response({:error, :not_in_game})
    assert LiveClientFake.all_game_data() == {:error, :not_in_game}

    LiveClientFake.reset()
    assert {:ok, %{"allPlayers" => _}} = LiveClientFake.all_game_data()
  end
end
