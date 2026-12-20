defmodule ElixirLolCodeWeb.ChampSelectLiveTest do
  # Globale Fakes (ChampSelectFake, LiveClientFake, Memory-Stores, Caches) → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog
  import ElixirLolCode.InsightsFactory
  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    ChampSelectFake,
    LaneStoreMemory,
    LiveClientFake,
    MatchStoreMemory,
    MetaStoreMemory,
    NotesStoreMemory,
    RankHistoryStoreMemory
  }

  alias ElixirLolCode.{Meta, StaticData}
  alias ElixirLolCode.Matches.TrackedPlayer

  @puuid "PUUID-ME"
  @page "/summoners/euw1/Faker%20Fan-EUW/champ-select"

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    LaneStoreMemory.reset()
    RankHistoryStoreMemory.reset()
    MetaStoreMemory.reset()
    ChampSelectFake.reset()
    LiveClientFake.put_response({:error, :not_in_game})
    Meta.clear_cache()
    StaticData.clear_cache()

    on_exit(fn ->
      ChampSelectFake.reset()
      LiveClientFake.reset()
      Meta.clear_cache()
      StaticData.clear_cache()
    end)
  end

  defp track_me do
    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: @puuid,
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1",
        last_synced_at: DateTime.utc_now()
      })

    games =
      for {champion, n, wins, opponent} <- [
            {"Ahri", 10, 6, nil},
            {"Lux", 6, 4, nil},
            {"Ahri", 4, 1, "Zed"},
            {"Ahri", 3, 0, "MonkeyKing"}
          ],
          i <- 1..n do
        game(
          puuid: @puuid,
          champion_name: champion,
          win: i <= wins,
          opponent_champion_name: opponent
        )
      end

    MatchStoreMemory.put_games(games)
    fill_summary(30)

    ingest_rows([
      champion_stat("Zed", "MIDDLE", 300, 150),
      champion_stat("Jinx", "BOTTOM", 300, 150),
      matchup_stat("Lux", "MIDDLE", "Zed", 120, 66),
      matchup_stat("Malzahar", "MIDDLE", "Zed", 100, 58)
    ])
  end

  defp settle(view) do
    with_log(fn ->
      for _ <- 1..3, do: render_async(view, 2_000)
    end)

    view
  end

  describe "overview tile" do
    test "shows picks and bans during champ select", %{conn: conn} do
      track_me()
      ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})

      {:ok, view, _html} = live(conn, ~p"/")
      settle(view)

      assert has_element?(view, ~s|#dashboard-live[data-state="champ_select"]|)
      assert has_element?(view, "#champ-select-turn", "Du wählst gerade")
      assert has_element?(view, "#champ-select-role", "Rolle: Mid")
      assert has_element?(view, "#champ-select-opponent", "Zed")
      assert has_element?(view, "#champ-select-picks", "Picks gegen Zed")
      assert has_element?(view, ~s|#champ-select-picks li[data-champion="Lux"]|, "55,0 %")
      assert has_element?(view, ~s|#champ-select-bans li[data-champion="MonkeyKing"]|, "Wukong")
      refute has_element?(view, ~s|#champ-select-bans li[data-champion="Zed"]|)

      assert has_element?(
               view,
               ~s|#champ-select-link[href="/summoners/euw1/Faker%20Fan-EUW/champ-select"]|
             )
    end

    test "regular live tile when not in champ select or the client is off", %{conn: conn} do
      track_me()

      {:ok, view, _html} = live(conn, ~p"/")
      settle(view)
      assert has_element?(view, ~s|#dashboard-live[data-state="not_in_game"]|)
      refute has_element?(view, "#champ-select-picks")

      ChampSelectFake.put_response({:error, :not_in_champ_select})
      {:ok, view, _html} = live(conn, ~p"/")
      settle(view)
      assert has_element?(view, ~s|#dashboard-live[data-state="not_in_game"]|)
    end

    test "the tile switches back when champ select ends", %{conn: conn} do
      track_me()
      ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})

      {:ok, view, _html} = live(conn, ~p"/")
      settle(view)
      assert has_element?(view, ~s|#dashboard-live[data-state="champ_select"]|)

      ChampSelectFake.put_response({:error, :not_in_champ_select})
      send(view.pid, :dashboard_poll)
      settle(view)
      assert has_element?(view, ~s|#dashboard-live[data-state="not_in_game"]|)
    end
  end

  describe "champ select page" do
    test "board, picks and bans", %{conn: conn} do
      track_me()
      ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})

      {:ok, view, _html} = live(conn, @page)
      settle(view)

      assert has_element?(view, "#champ-select-board")
      assert has_element?(view, ~s|#champ-select-enemies img[alt="Zed"]|)
      assert has_element?(view, ~s|#champ-select-banned img[alt="Garen"]|)
      assert has_element?(view, ~s|#champ-select-picks li[data-champion="Lux"]|)
      assert has_element?(view, ~s|#champ-select-picks li[data-champion="Ahri"]|)
      assert has_element?(view, ~s|#champ-select-bans li[data-champion="MonkeyKing"]|)

      assert has_element?(
               view,
               ~s|#champ-select-bans li[data-champion="MonkeyKing"]|,
               "Banne Wukong: du 0 von 3 gegen ihn gewonnen"
             )

      assert has_element?(view, "#champ-select-bans .ban-value", "Prozentpunkte Winrate je Spiel")
      assert has_element?(view, ~s|#nav-live[aria-current="page"]|)

      # Rang nach dem kombinierten Score des Pick-Helfers (Mischung + Comfort)
      assert has_element?(
               view,
               ~s|#champ-select-picks li:first-child[data-champion="Lux"]|,
               "Comfort-Pick"
             )

      assert has_element?(
               view,
               ~s|#champ-select-picks li[data-champion="Ahri"]|,
               "läuft es insgesamt schwächer"
             )
    end

    test "a pick against the lane opponent opens the pick helper's matchup card", %{conn: conn} do
      NotesStoreMemory.reset()
      track_me()
      ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})

      {:ok, view, _html} = live(conn, @page)
      settle(view)

      assert has_element?(
               view,
               ~s|#champ-select-picks li[data-champion="Ahri"]|,
               "Deine Bilanz gegen Zed: 1/3 (25 %)"
             )

      refute has_element?(view, "#champ-select-bans [role=button]")
      refute has_element?(view, "#champ-select-card-Ahri-card")

      view |> element("#champ-select-card-Ahri [role=button]") |> render_click()
      settle(view)

      card = view |> element("#champ-select-card-Ahri-card") |> render()
      assert card =~ "Ahri vs. Zed – warum?"
      assert card =~ "Deine Bilanz gegen Zed: 1/3 (25 %)"
      assert card =~ "Noch keine Notiz zu diesem Matchup."

      assert has_element?(
               view,
               ~s|#champ-select-card-Ahri-card-note a[href="/summoners/euw1/Faker%20Fan-EUW/notes?champion=Ahri&opponent=Zed"]|,
               "Notiz anlegen"
             )

      assert has_element?(
               view,
               ~s|#champ-select-card-Ahri-card-games a[href^="/summoners/euw1/Faker%20Fan-EUW/games/"]|
             )

      # Polling rendert neu – die Karte bleibt offen.
      send(view.pid, :champ_select_poll)
      settle(view)
      assert has_element?(view, "#champ-select-card-Ahri-card")
    end

    test "strong counters outside the pool open the counter matchup card", %{conn: conn} do
      track_me()
      ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})

      {:ok, view, _html} = live(conn, @page)
      settle(view)

      assert has_element?(view, "#champ-select-counters", "Starke Konter (nicht in deinem Pool)")

      assert has_element?(
               view,
               ~s|#champ-select-counters li[data-champion="Malzahar"]|,
               "Meta-Konter: 58 % aus 100 Spielen gegen Zed"
             )

      refute has_element?(view, ~s|#champ-select-counters li[data-champion="Lux"]|)

      view |> element("#champ-select-counter-Malzahar [role=button]") |> render_click()
      settle(view)
      assert has_element?(view, "#champ-select-counter-Malzahar-card", "Malzahar vs. Zed")
    end

    test "draft flow: hover → lock → enemies visible", %{conn: conn} do
      track_me()

      # Garen nicht gebannt, sondern Top-Hover: mit Lee Sin (Jungle) ein reines AD-Team.
      base =
        ChampSelectFake.fixture()
        |> Map.put("bans", %{"myTeamBans" => [412], "theirTeamBans" => [136]})
        |> Map.update!("actions", fn [bans | rest] ->
          [
            Enum.map(bans, &if(&1["championId"] == 86, do: %{&1 | "championId" => 0}, else: &1))
            | rest
          ]
        end)
        |> Map.update!("myTeam", fn [top | rest] ->
          [%{top | "championPickIntent" => 86} | rest]
        end)

      hover =
        base
        |> Map.update!("theirTeam", fn team -> Enum.map(team, &%{&1 | "championId" => 0}) end)
        |> Map.update!("actions", fn actions ->
          for group <- actions do
            Enum.map(group, fn action ->
              if action["type"] == "pick" and action["isAllyAction"] == false,
                do: %{action | "championId" => 0, "completed" => false},
                else: action
            end)
          end
        end)
        |> Map.update!("myTeam", fn team ->
          Enum.map(team, fn
            %{"cellId" => 2} = me -> %{me | "championId" => 0, "championPickIntent" => 103}
            member -> member
          end)
        end)

      lock_actions = fn raw ->
        Map.update!(raw, "actions", fn actions ->
          for group <- actions do
            Enum.map(group, fn
              %{"actorCellId" => 2, "type" => "pick"} = mine ->
                %{mine | "completed" => true, "isInProgress" => false}

              action ->
                action
            end)
          end
        end)
      end

      locked =
        hover
        |> lock_actions.()
        |> Map.update!("myTeam", fn team ->
          Enum.map(team, fn
            %{"cellId" => 2} = me -> %{me | "championId" => 103}
            member -> member
          end)
        end)

      # 1. Hover: noch kein Gegner → Pool-Picks mit Draft-Begründung, Bann-Vorschläge, keine Konter.
      ChampSelectFake.put_response({:ok, hover})
      {:ok, view, _html} = live(conn, @page)
      settle(view)

      assert has_element?(view, "#champ-select-turn", "Du wählst gerade")
      assert has_element?(view, "#champ-select-picks", "Picks aus deinem Pool")

      assert has_element?(
               view,
               ~s|#champ-select-picks li[data-champion="Lux"] li[data-kind="damage_mix"]|,
               "Team: Dein Team hat bisher nur AD-Schaden – Lux bringt Magieschaden (+3)"
             )

      refute has_element?(view, "#champ-select-counters")

      assert has_element?(
               view,
               ~s|#champ-select-bans li[data-champion="Zed"]|,
               "Banne Zed: du 1 von 4 gegen ihn gewonnen"
             )

      assert has_element?(
               view,
               ~s|#champ-select-bans li[data-champion="MonkeyKing"]|,
               "Banne Wukong"
             )

      # 2. Lock: Pick abgeschlossen, Vorschläge bleiben.
      ChampSelectFake.put_response({:ok, locked})
      send(view.pid, :champ_select_poll)
      settle(view)

      refute has_element?(view, "#champ-select-turn")
      assert has_element?(view, ~s|#champ-select-picks li[data-champion="Lux"]|)

      # 3. Gegner sichtbar: Zed ist Lane-Gegner → Matchup-Picks, Konter, Zed nicht mehr bannbar.
      ChampSelectFake.put_response({:ok, lock_actions.(base)})
      send(view.pid, :champ_select_poll)
      settle(view)

      assert has_element?(view, "#champ-select-opponent", "Zed")
      assert has_element?(view, "#champ-select-picks", "Picks gegen Zed")

      assert has_element?(
               view,
               ~s|#champ-select-picks li[data-champion="Lux"]|,
               "Nur Meta-Daten: Lux gewinnt 55 % gegen Zed"
             )

      assert has_element?(
               view,
               ~s|#champ-select-picks li[data-champion="Lux"] li[data-kind="damage_mix"]|
             )

      assert has_element?(view, ~s|#champ-select-counters li[data-champion="Malzahar"]|)
      refute has_element?(view, ~s|#champ-select-bans li[data-champion="Zed"]|)

      assert has_element?(
               view,
               ~s|#champ-select-bans li[data-champion="MonkeyKing"]|,
               "Banne Wukong"
             )
    end

    test "blind pick: prediction and safest picks until the lane opponent is locked",
         %{conn: conn} do
      track_me()

      # Gegner haben noch nichts gepickt; ich hovere Ahri.
      no_enemies =
        ChampSelectFake.fixture()
        |> Map.update!("theirTeam", fn team -> Enum.map(team, &%{&1 | "championId" => 0}) end)
        |> Map.update!("actions", fn actions ->
          for group <- actions do
            Enum.map(group, fn action ->
              if action["type"] == "pick" and action["isAllyAction"] == false,
                do: %{action | "championId" => 0, "completed" => false},
                else: action
            end)
          end
        end)

      ChampSelectFake.put_response({:ok, no_enemies})
      {:ok, view, _html} = live(conn, @page)
      settle(view)

      # Meta-Pickrate Mid: nur Zed; eigene Begegnungen Zed 4, Wukong 3:
      # Zed = (4 + 20) / 27 = 89 %, Wukong = 3 / 27 = 11 %
      assert has_element?(view, "#champ-select-blind", "Blind-Pick")

      assert has_element?(
               view,
               "#blind-prediction-text",
               "Wahrscheinlich gegen dich: Zed 89 %, Wukong 11 %"
             )

      assert has_element?(view, ~s|#blind-prediction li[data-champion="Zed"] img[alt="Zed"]|)
      assert has_element?(view, ~s|#blind-prediction li[data-champion="MonkeyKing"]|, "11 %")

      # Hover Ahri: schlimmster wahrscheinlicher Gegner (gemischt mit 50 % ohne Meta-Duell).
      assert has_element?(
               view,
               ~s|#blind-focus[data-champion="Ahri"]|,
               "Mit Ahri: schlimmster wahrscheinlicher Gegner Wukong"
             )

      # Lux: Meta 55 % gegen Zed → sicherster Blind-Pick.
      assert has_element?(view, ~s|#blind-picks li:first-child[data-champion="Lux"]|)

      assert has_element?(
               view,
               ~s|#blind-picks li[data-champion="Lux"]|,
               "Lux: Ø 54 % gegen die 2 häufigsten Mid-Gegner, schlechtestes Duell 50 % (gegen Wukong)"
             )

      assert has_element?(view, ~s|#blind-picks li[data-champion="Ahri"] .blind-risk|, "Streuung")
      # Die bisherige Pool-Liste bleibt darunter.
      assert has_element?(view, "#champ-select-picks", "Picks aus deinem Pool")

      # Gegner lockt Zed → Matchup-Ranking statt Blind-Pick.
      ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})
      send(view.pid, :champ_select_poll)
      settle(view)

      refute has_element?(view, "#champ-select-blind")
      assert has_element?(view, "#champ-select-picks", "Picks gegen Zed")
    end

    test "blind pick: banned and picked champions leave the prediction", %{conn: conn} do
      track_me()

      # Zed gebannt (statt Garen), Gegner-Picks offen → nur Wukong bleibt.
      raw =
        ChampSelectFake.fixture()
        |> Map.put("bans", %{"myTeamBans" => [238, 412], "theirTeamBans" => [136]})
        |> Map.update!("theirTeam", fn team -> Enum.map(team, &%{&1 | "championId" => 0}) end)
        |> Map.update!("actions", fn actions ->
          for group <- actions do
            Enum.map(group, fn action ->
              cond do
                action["type"] == "ban" and action["championId"] == 86 ->
                  %{action | "championId" => 238}

                action["type"] == "pick" and action["isAllyAction"] == false ->
                  %{action | "championId" => 0, "completed" => false}

                true ->
                  action
              end
            end)
          end
        end)

      ChampSelectFake.put_response({:ok, raw})
      {:ok, view, _html} = live(conn, @page)
      settle(view)

      assert has_element?(
               view,
               "#blind-prediction-text",
               "Wahrscheinlich gegen dich: Wukong 100 %"
             )

      refute has_element?(view, ~s|#blind-prediction li[data-champion="Zed"]|)
    end

    test "idle states", %{conn: conn} do
      track_me()

      {:ok, view, _html} = live(conn, @page)
      settle(view)
      assert has_element?(view, ~s|#champ-select-idle[data-state="client_not_running"]|)

      ChampSelectFake.put_response({:error, :not_in_champ_select})
      send(view.pid, :champ_select_poll)
      settle(view)

      assert has_element?(
               view,
               ~s|#champ-select-idle[data-state="not_in_champ_select"]|,
               "Gerade keine Champion-Auswahl"
             )
    end

    test "untracked player", %{conn: conn} do
      {:ok, view, _html} = live(conn, @page)
      assert has_element?(view, "#champ-select-error", "nicht getrackt")
    end
  end

  describe "pick feedback" do
    alias ElixirLolCode.Adapters.PickSnapshotStoreMemory
    alias ElixirLolCode.PickFeedback.Snapshot

    defp locked_fixture do
      Map.update!(ChampSelectFake.fixture(), "actions", fn actions ->
        Enum.map(actions, fn turn ->
          Enum.map(
            turn,
            &if(&1["id"] == 15,
              do: %{&1 | "completed" => true, "isInProgress" => false},
              else: &1
            )
          )
        end)
      end)
    end

    defp snapshots, do: PickSnapshotStoreMemory.list_snapshots(@puuid, [])

    defp wait_for_snapshot(tries \\ 50) do
      case snapshots() do
        [] when tries > 0 ->
          Process.sleep(20)
          wait_for_snapshot(tries - 1)

        list ->
          list
      end
    end

    test "locking the own pick writes exactly one snapshot", %{conn: conn} do
      PickSnapshotStoreMemory.reset()
      track_me()

      # vor dem Lock: nichts
      ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})
      {:ok, view, _html} = live(conn, @page)
      settle(view)
      Process.sleep(50)
      assert snapshots() == []

      ChampSelectFake.put_response({:ok, locked_fixture()})
      send(view.pid, :champ_select_poll)
      settle(view)

      assert [%Snapshot{} = snapshot] = wait_for_snapshot()
      assert snapshot.champion == "Ahri"
      assert snapshot.role == "MIDDLE"
      assert snapshot.opponent == "Zed"
      assert snapshot.rank != nil
      assert Enum.any?(snapshot.suggestions, &(&1.champion == "Lux" and &1.kind == :pool))
      assert Enum.any?(snapshot.suggestions, &(&1.kind == :counter))
      assert length(snapshot.suggestions) <= 5

      # weitere Polls und eine zweite offene Seite (Übersicht) schreiben keine zweite Zeile
      send(view.pid, :champ_select_poll)
      settle(view)
      {:ok, dashboard, _html} = live(conn, ~p"/")
      settle(dashboard)
      Process.sleep(100)
      assert [%Snapshot{id: id}] = snapshots()
      assert id == snapshot.id
    end
  end
end
