defmodule ElixirLolCode.Sync.Supervisor do
  @moduledoc """
  Prozessbaum des Syncs: Registry der Worker (eine pro PUUID), DynamicSupervisor
  für die Worker und der `Sync.AutoScheduler`.
  """
  use Supervisor

  def start_link(opts \\ []), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    children = [
      {Registry, keys: :unique, name: ElixirLolCode.Sync.Registry},
      {DynamicSupervisor, name: ElixirLolCode.Sync.WorkerSupervisor, strategy: :one_for_one},
      ElixirLolCode.Sync.AutoScheduler
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end
end
