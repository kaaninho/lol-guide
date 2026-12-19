defmodule ElixirLolCode.Adapters.CrawlStoreMemoryTest do
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.CrawlStoreMemory

  setup do
    CrawlStoreMemory.reset()
    :ok
  end

  use ElixirLolCode.CrawlStoreContract, store: CrawlStoreMemory
end
