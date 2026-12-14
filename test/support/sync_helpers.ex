defmodule ElixirLolCode.SyncTestHelpers do
  @moduledoc "Testhilfen für Sync: Worker stoppen und Speicher leeren."

  alias ElixirLolCode.Adapters.MatchStoreMemory

  @doc "Beendet alle Sync-Worker (inkl. laufender Läufe) und leert MatchStoreMemory."
  def reset_sync! do
    supervisor = ElixirLolCode.Sync.WorkerSupervisor

    for {_, pid, _, _} <- DynamicSupervisor.which_children(supervisor), is_pid(pid) do
      DynamicSupervisor.terminate_child(supervisor, pid)
    end

    MatchStoreMemory.reset()
  end
end
