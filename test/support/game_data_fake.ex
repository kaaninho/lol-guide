defmodule ElixirLolCode.Adapters.GameDataFake do
  @moduledoc "Test-Adapter für `Ports.GameData` mit einem kleinen festen `champion.json`."
  @behaviour ElixirLolCode.Ports.GameData

  # {id, numerischer key, Anzeigename} wie in Data Dragons champion.json
  @champions [
    {"Ahri", "103", "Ahri"},
    {"AurelionSol", "136", "Aurelion Sol"},
    {"Chogath", "31", "Cho'Gath"},
    {"MonkeyKing", "62", "Wukong"},
    {"Lux", "99", "Lux"},
    {"Garen", "86", "Garen"},
    {"LeeSin", "64", "Lee Sin"},
    {"Jinx", "222", "Jinx"},
    {"Thresh", "412", "Thresh"},
    {"Zed", "238", "Zed"}
  ]

  @impl true
  def champions("0.0.0"), do: {:error, :not_found}

  def champions(_version) do
    {:ok,
     %{
       "type" => "champion",
       "data" =>
         Map.new(@champions, fn {id, key, name} ->
           {id, %{"id" => id, "key" => key, "name" => name}}
         end)
     }}
  end
end
