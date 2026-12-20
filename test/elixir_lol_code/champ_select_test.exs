defmodule ElixirLolCode.ChampSelectTest do
  # Globale Fakes (ChampSelectFake, Memory-Stores, Meta-Cache) → nicht async.
  use ExUnit.Case, async: false

  import ElixirLolCode.InsightsFactory
  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.{ChampSelectFake, MatchStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.{ChampSelect, Meta}
  alias ElixirLolCode.ChampSelect.{Advice, Session, Suggestion}

  @puuid "PUUID-ME"

  setup do
    MatchStoreMemory.reset()
    MetaStoreMemory.reset()
    ChampSelectFake.reset()
    Meta.clear_cache()

    on_exit(fn ->
      ChampSelectFake.reset()
      Meta.clear_cache()
    end)
  end

  defp games(champion, n, wins, attrs \\ []) do
    for i <- 1..n do
      game(Keyword.merge([puuid: @puuid, champion_name: champion, win: i <= wins], attrs))
    end
  end

  describe "session/0" do
    test "maps champion ids to Data Dragon ids" do
      ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})

      assert {:ok, %Session{role: "MIDDLE", my_champion: "Ahri", my_action: :pick} = session} =
               ChampSelect.session()

      assert Enum.map(session.enemies, & &1.champion) == ["Zed", "Jinx"]
    end

    test "passes adapter errors through" do
      assert ChampSelect.session() == {:error, :client_not_running}

      ChampSelectFake.put_response({:error, :not_in_champ_select})
      assert ChampSelect.session() == {:error, :not_in_champ_select}

      ChampSelectFake.put_response({:ok, %{"unexpected" => true}})
      assert ChampSelect.session() == {:error, :invalid_session}
    end
  end

  describe "suggestions/2" do
    setup do
      ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})

      MatchStoreMemory.put_games(
        games("Ahri", 10, 6) ++
          games("Ahri", 4, 1, opponent_champion_name: "Zed") ++
          games("Lux", 6, 4) ++
          games("Ahri", 3, 0, opponent_champion_name: "MonkeyKing") ++
          games("Garen", 5, 5, team_position: "TOP")
      )

      fill_summary(2000)

      ingest_rows([
        champion_stat("Zed", "MIDDLE", 300, 150),
        champion_stat("Jinx", "BOTTOM", 300, 150),
        champion_stat("Ahri", "MIDDLE", 400, 208),
        matchup_stat("Ahri", "MIDDLE", "Zed", 120, 54),
        matchup_stat("Lux", "MIDDLE", "Zed", 120, 66),
        matchup_stat("Malzahar", "MIDDLE", "Zed", 100, 58),
        matchup_stat("Kassadin", "MIDDLE", "Zed", 100, 45)
      ])

      {:ok, session} = ChampSelect.session()
      {:ok, session: session}
    end

    test "picks against the lane opponent and bans from own lane history", %{session: session} do
      assert %Advice{} = advice = ChampSelect.suggestions(@puuid, session)

      assert advice.role == "MIDDLE"
      assert advice.role_source == :assigned
      assert advice.opponent == "Zed"
      assert advice.opponent_basis == :meta_role
      assert advice.names["MonkeyKing"] == "Wukong"

      assert [%Suggestion{champion: "Lux"} = lux, %Suggestion{champion: "Ahri"} = ahri] =
               advice.picks

      assert lux.basis == :matchup
      assert lux.win_rate.meta == 55.0
      assert lux.meta_source.games == 120
      assert ahri.win_rate.own_games == 4
      assert ahri.reason =~ "Deine Bilanz gegen Zed: 1/3 (25 %)"

      # Zed ist schon gepickt → kein Ban-Vorschlag; Wukong 0 von 3.
      assert [%Suggestion{champion: "MonkeyKing"} = ban] = advice.bans

      assert ban.reason =~
               "Banne Wukong: du 0 von 3 gegen ihn gewonnen, in 13 % deiner Mid-Spiele dabei"
    end

    test "strong meta counters outside the pool against the lane opponent", %{session: session} do
      advice = ChampSelect.suggestions(@puuid, session)

      # Lux ist im Pool, Kassadin unter 52 % → nur Malzahar.
      assert [%ElixirLolCode.PickHelper.Counter{champion: "Malzahar"} = counter] =
               advice.counters

      assert counter.opponent == "Zed"
      assert hd(counter.reasons) =~ "Meta-Konter: 58 % aus 100 Spielen gegen Zed"

      assert ChampSelect.suggestions(@puuid, %{session | enemies: []}).counters == []
    end

    test "bans include frequent meta champions the pool struggles against", %{session: session} do
      ingest_rows([
        champion_stat("Veigar", "MIDDLE", 200, 110),
        matchup_stat("Ahri", "MIDDLE", "Veigar", 100, 40)
      ])

      Meta.clear_cache()
      advice = ChampSelect.suggestions(@puuid, session)

      # Veigar: nie gespielt, Ahri (gehovert) 40 % gegen ihn, Pickrate 200 / 2000 = 10 %.
      assert %Suggestion{} = veigar = Enum.find(advice.bans, &(&1.champion == "Veigar"))
      assert veigar.meta_pick_rate == 10.0

      assert veigar.reason ==
               "Banne Veigar: noch kein eigenes Duell, Meta-Pickrate 10 % · Meta 40,0 % für Ahri"

      assert Enum.map(advice.bans, & &1.champion) -- ["Veigar", "MonkeyKing"] == []
    end

    test "falls back to the main role without an assigned position", %{session: session} do
      advice = ChampSelect.suggestions(@puuid, %{session | role: nil})
      assert advice.role == "MIDDLE"
      assert advice.role_source == :main_role
    end

    test "a player without games gets no suggestions", %{session: session} do
      advice = ChampSelect.suggestions("someone-else", %{session | role: nil})
      assert advice.role == nil
      assert advice.picks == []
      assert advice.bans == []
    end
  end
end
