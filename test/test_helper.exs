ExUnit.start()
{:ok, _} = ElixirLolCode.Adapters.MatchStoreMemory.start_link()
{:ok, _} = ElixirLolCode.Adapters.RankHistoryStoreMemory.start_link()
Ecto.Adapters.SQL.Sandbox.mode(ElixirLolCode.Repo, :manual)
