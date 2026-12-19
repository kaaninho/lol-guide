defmodule ElixirLolCode.Adapters.MetaStoreMemoryTest do
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.MetaStoreMemory

  setup do
    MetaStoreMemory.reset()
    :ok
  end

  use ElixirLolCode.MetaStoreContract, store: MetaStoreMemory
end
