defmodule ElixirLolCode.ChampSelectContract do
  @moduledoc """
  Gemeinsame Vertragstests für `ElixirLolCode.Ports.ChampSelectClient`-Adapter.

      use ElixirLolCode.ChampSelectContract, adapter: ElixirLolCode.Adapters.ChampSelectFake

  Das nutzende Modul sorgt dafür, dass der Adapter die Fixture
  `fixtures/champ_select/session.json` liefert (Fake: `put_response/1`, HTTP: `Req.Test`-Stub
  und Lockfile).
  """

  defmacro __using__(opts) do
    quote do
      @adapter unquote(Keyword.fetch!(opts, :adapter))

      test "session/0 returns the raw champ select session (contract)" do
        assert {:ok, %{"localPlayerCellId" => cell, "myTeam" => my_team, "actions" => actions}} =
                 @adapter.session()

        assert is_integer(cell)
        assert Enum.any?(my_team, &(&1["cellId"] == cell))
        assert Enum.all?(actions, &is_list/1)

        assert {:ok, %ElixirLolCode.ChampSelect.Session{}} =
                 ElixirLolCode.ChampSelect.Core.session(elem(@adapter.session(), 1), %{})
      end
    end
  end
end
