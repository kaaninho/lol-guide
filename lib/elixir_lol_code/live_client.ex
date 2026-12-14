defmodule ElixirLolCode.LiveClient do
  @moduledoc """
  Imperative Shell für die Live Client Data API (laufendes Spiel auf DIESEM PC).

  Holt `allgamedata` über den Port `LiveClient` und übersetzt es mit
  `LiveClient.Core.snapshot/2` (Champion-Namen aus `Champions` als Rückfall für die IDs).
  """

  alias ElixirLolCode.Champions
  alias ElixirLolCode.LiveClient.{Core, Snapshot}
  alias ElixirLolCode.Ports.LiveClient, as: Port

  @spec snapshot() :: {:ok, Snapshot.t()} | {:error, Port.error() | :invalid_game_data}
  def snapshot do
    with {:ok, raw} <- Port.impl().all_game_data() do
      Core.snapshot(raw, Champions.names())
    end
  end

  @doc "Gehört der Snapshot zur Riot-ID (\"Name#TAG\")? Siehe `LiveClient.Core.belongs_to?/2`."
  defdelegate belongs_to?(snapshot, riot_id), to: Core
end
