defmodule ElixirLolCode.Adapters.SettingsStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.SettingsStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  Werte werden wie in SQLite über JSON abgelegt (String-Schlüssel).
  """
  @behaviour ElixirLolCode.Ports.SettingsStore

  use Agent

  def start_link(_opts \\ []), do: Agent.start_link(fn -> %{} end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> %{} end)

  @impl true
  def get(key) when is_binary(key), do: Agent.get(__MODULE__, &Map.get(&1, key))

  @impl true
  def put(key, value) when is_binary(key) and is_map(value) do
    with {:ok, json} <- Jason.encode(value) do
      Agent.update(__MODULE__, &Map.put(&1, key, Jason.decode!(json)))
    end
  end
end
