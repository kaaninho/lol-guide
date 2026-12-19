defmodule ElixirLolCode.Adapters.ChampSelectFake do
  @moduledoc """
  Test-Adapter für `Ports.ChampSelectClient`.

  Standard: `{:error, :client_not_running}` (damit Seiten ohne Champion-Auswahl wie bisher
  aussehen). `fixture/0` ist eine realistische Session aus
  `test/support/fixtures/champ_select/session.json` (lokaler Spieler: Zelle 2, Mitte,
  wählt Ahri; Gegner haben Zed und Jinx gepickt; Bans Garen, Thresh, Aurelion Sol).
  Mit `put_response/1` lässt sich die Antwort global setzen (Application-Env, weil die
  LiveView in einem anderen Prozess fragt) → nutzende Tests `async: false` und `reset/0`.
  """
  @behaviour ElixirLolCode.Ports.ChampSelectClient

  @fixture Path.expand("fixtures/champ_select/session.json", __DIR__)
  @external_resource @fixture

  @doc "Rohe Fixture als Map."
  @spec fixture() :: map()
  def fixture, do: @fixture |> File.read!() |> Jason.decode!()

  @doc "Setzt die Antwort (`{:ok, map}` oder `{:error, reason}`)."
  @spec put_response({:ok, map()} | {:error, term()}) :: :ok
  def put_response(response), do: Application.put_env(:elixir_lol_code, __MODULE__, response)

  @doc "Zurück zum Standard (Client läuft nicht)."
  @spec reset() :: :ok
  def reset, do: Application.delete_env(:elixir_lol_code, __MODULE__)

  @impl true
  def session do
    Application.get_env(:elixir_lol_code, __MODULE__, {:error, :client_not_running})
  end
end
