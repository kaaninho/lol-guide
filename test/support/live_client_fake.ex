defmodule ElixirLolCode.Adapters.LiveClientFake do
  @moduledoc """
  Test-Adapter für `Ports.LiveClient`.

  Standard: `test/support/fixtures/live_client/allgamedata.json` (Faker Fan#EUW spielt
  Ahri). Mit `put_response/1` lässt sich die Antwort global überschreiben (Application-Env,
  weil die LiveView in einem anderen Prozess fragt) → nutzende Tests `async: false` und
  `reset/0` im `setup`.
  """
  @behaviour ElixirLolCode.Ports.LiveClient

  @fixture Path.expand("fixtures/live_client/allgamedata.json", __DIR__)
  @external_resource @fixture

  @doc "Rohe Fixture als Map."
  @spec fixture() :: map()
  def fixture, do: @fixture |> File.read!() |> Jason.decode!()

  @doc "Überschreibt die Antwort (`{:ok, map}` oder `{:error, reason}`)."
  @spec put_response({:ok, map()} | {:error, term()}) :: :ok
  def put_response(response), do: Application.put_env(:elixir_lol_code, __MODULE__, response)

  @doc "Zurück zur Fixture."
  @spec reset() :: :ok
  def reset, do: Application.delete_env(:elixir_lol_code, __MODULE__)

  @impl true
  def all_game_data do
    case Application.get_env(:elixir_lol_code, __MODULE__) do
      nil -> {:ok, fixture()}
      response -> response
    end
  end
end
