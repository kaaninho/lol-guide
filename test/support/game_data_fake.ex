defmodule ElixirLolCode.Adapters.GameDataFake do
  @moduledoc "Test-Adapter für `Ports.GameData` mit einem kleinen festen `champion.json`."
  @behaviour ElixirLolCode.Ports.GameData

  @champions %{
    "Ahri" => "Ahri",
    "AurelionSol" => "Aurelion Sol",
    "Chogath" => "Cho'Gath",
    "MonkeyKing" => "Wukong",
    "Lux" => "Lux"
  }

  @impl true
  def champions("0.0.0"), do: {:error, :not_found}

  def champions(_version) do
    {:ok,
     %{
       "type" => "champion",
       "data" => Map.new(@champions, fn {id, name} -> {id, %{"id" => id, "name" => name}} end)
     }}
  end
end
