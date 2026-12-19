# render_async und assert_receive warten standardmäßig nur 100 ms; unter Last zu knapp.
ExUnit.start(assert_receive_timeout: 1_000)
{:ok, _} = ElixirLolCode.Adapters.MatchStoreMemory.start_link()
{:ok, _} = ElixirLolCode.Adapters.RankHistoryStoreMemory.start_link()
{:ok, _} = ElixirLolCode.Adapters.BuildStoreMemory.start_link()
Ecto.Adapters.SQL.Sandbox.mode(ElixirLolCode.Repo, :manual)
{:ok, _} = ElixirLolCode.Adapters.LaneStoreMemory.start_link()
{:ok, _} = ElixirLolCode.Adapters.MetaStoreMemory.start_link()
{:ok, _} = ElixirLolCode.Adapters.CrawlStoreMemory.start_link()
