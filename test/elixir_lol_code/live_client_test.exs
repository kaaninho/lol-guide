defmodule ElixirLolCode.LiveClientTest do
  # Globale Fake-Antwort → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.LiveClientFake
  alias ElixirLolCode.LiveClient

  setup do
    LiveClientFake.reset()
    on_exit(&LiveClientFake.reset/0)
  end

  test "snapshot/0 translates the port's answer" do
    assert {:ok, snapshot} = LiveClient.snapshot()
    assert snapshot.me.champion_id == "Ahri"
    assert LiveClient.belongs_to?(snapshot, "Faker Fan#EUW")
  end

  test "snapshot/0 passes errors through" do
    LiveClientFake.put_response({:error, :not_in_game})
    assert LiveClient.snapshot() == {:error, :not_in_game}

    LiveClientFake.put_response({:ok, %{"foo" => 1}})
    assert LiveClient.snapshot() == {:error, :invalid_game_data}
  end
end
