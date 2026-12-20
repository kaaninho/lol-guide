defmodule ElixirLolCodeWeb.InsightsLiveTest do
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsUiFixtures
  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.{MatchStoreMemory, MetaStoreMemory, NotesStoreMemory}
  alias ElixirLolCode.Meta
  alias ElixirLolCode.Notes.Note

  @path "/summoners/euw1/Faker Fan-EUW/insights"
  @encoded "/summoners/euw1/Faker%20Fan-EUW/insights"

  setup do
    MatchStoreMemory.reset()
    MetaStoreMemory.reset()
    Meta.clear_cache()
    on_exit(&Meta.clear_cache/0)
    :ok
  end

  test "empty state links to the profile page", %{conn: conn} do
    {:ok, view, html} = live(conn, @path)
    assert html =~ "insights-loading"

    html = render_async(view, 2_000)
    assert html =~ "Noch keine Spiele gespeichert"
    assert has_element?(view, ~s|#insights-empty a[href="/summoners/euw1/Faker%20Fan-EUW"]|)
  end

  test "error state for unknown summoner", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Missing-EUW/insights")
    assert render_async(view, 2_000) =~ "Beschwörer nicht gefunden"
  end

  test "overview tiles colour each part on its own", %{conn: conn} do
    strong = for n <- 1..8, do: player_game(n, champion_name: "Ahri", win: n != 1)

    weak =
      for n <- 11..18, do: player_game(n, champion_name: "Briar", win: n == 11)

    MatchStoreMemory.put_games(strong ++ weak)

    {:ok, view, _html} = live(conn, @path)
    render_async(view, 2_000)

    assert has_element?(
             view,
             "#summary-champion_pool .text-emerald-300",
             "Stärkster Pool-Champion: Ahri"
           )

    assert has_element?(view, "#summary-champion_pool .text-rose-300", "Schwächster: Briar")
    assert has_element?(view, ~s|#summary-champion_pool [aria-hidden="true"]|, "·")
    refute has_element?(view, "#summary-champion_pool.text-emerald-300")
  end

  describe "with stored games" do
    setup do
      MatchStoreMemory.put_games([
        player_game(1),
        player_game(2, win: false),
        player_game(3),
        player_game(4, champion_name: "Syndra", opponent_champion_name: "Akali"),
        player_game(5, champion_name: "Lux", team_position: "UTILITY")
      ])

      :ok
    end

    test "overview tab is the default and shows summary tiles", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      html = render_async(view, 2_000)

      for id <- ~w(insights-filters insights-tabs overview pick-helper summary-tiles) do
        assert has_element?(view, "##{id}"), "missing ##{id}"
      end

      assert has_element?(view, "#tab-overview[aria-current=page]")
      assert has_element?(view, ~s|#summary-matchups[href="#{@encoded}?tab=matchups"]|)
      refute has_element?(view, "#matchups")
      assert html =~ "4S 1N"
      # Gegner-Suche: leeres Feld → häufigste eigene Gegner zuerst.
      view |> element("#pick-enemy-input-0") |> render_click()
      assert has_element?(view, "#pick-enemy-list li:first-child[data-champion=Zed]")
      assert has_element?(view, "#pick-enemy-list li:nth-child(2)[data-champion=Akali]")
    end

    test "overview: how good is the picker (pick feedback)", %{conn: conn} do
      alias ElixirLolCode.Adapters.PickSnapshotStoreMemory
      alias ElixirLolCode.PickFeedback.Snapshot

      PickSnapshotStoreMemory.reset()
      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)
      render_async(view, 2_000)
      assert has_element?(view, "#pick-feedback", "Wie gut ist der Picker?")
      assert has_element?(view, "#pick-feedback-empty", "Noch keine Mitschriften")

      # Mitschrift 3 Minuten vor Spiel 1 (Ahri, gewonnen)
      {:ok, _} =
        PickSnapshotStoreMemory.put_snapshot(%Snapshot{
          puuid: "PUUID-ME",
          champion: "Ahri",
          locked_at: ~U[2026-11-02 18:57:00.000000Z],
          opponent: "Zed",
          suggestions: [%{champion: "Ahri", score: 54.0, kind: :pool}],
          rank: 1,
          score: 54.0,
          kind: :pool
        })

      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)
      render_async(view, 2_000)

      refute has_element?(view, "#pick-feedback-empty")
      assert has_element?(view, "#pick-feedback-summary", "Noch zu wenige Spiele (1/20)")
      assert has_element?(view, "#pick-feedback-top1", "noch zu wenige Spiele (1/20)")
      assert has_element?(view, "#pick-feedback-own", "noch zu wenige Spiele (0/20)")
      assert has_element?(view, "#pick-feedback-bucket-good", "54,0 %")
      assert has_element?(view, "#pick-feedback", "1 davon einem Solo/Duo-Spiel")
      PickSnapshotStoreMemory.reset()
    end

    test "each tab renders its sections, unknown tabs fall back to the overview", %{conn: conn} do
      for {tab, ids} <- [
            {"matchups", ~w(matchups)},
            {"champions", ~w(champion-pool)},
            {"lane", ~w(lane-phase)},
            {"team", ~w(synergies)},
            {"habits", ~w(tilt time-of-day game-length)},
            {"objectives", ~w(objectives)},
            {"patches", ~w(trend)},
            {"nonsense", ~w(overview pick-helper)}
          ] do
        {:ok, view, _html} = live(conn, @path <> "?tab=" <> tab)
        render_async(view, 2_000)

        for id <- ids do
          assert has_element?(view, "##{id}"), "tab #{tab}: missing ##{id}"
        end

        refute has_element?(view, "#overview") and tab != "nonsense"
      end
    end

    test "tab links patch the URL and keep the filters", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?min=1")
      render_async(view, 2_000)

      view |> element("#tab-champions") |> render_click()
      assert_patch(view, @encoded <> "?min=1&tab=champions")
      assert has_element?(view, "#champion-pool-table")
      assert has_element?(view, "#champion-pool-summary")
    end

    test "minimum games hide rows with a hint", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=champions")
      render_async(view, 2_000)

      table = view |> element("#champion-pool-table") |> render()
      assert table =~ "Ahri"
      refute table =~ "Syndra"

      assert view |> element("#champion-pool-table-hidden") |> render() =~
               "2 Zeilen mit weniger Spielen ausgeblendet"

      {:ok, view, _html} = live(conn, @path <> "?tab=champions&min=1")
      render_async(view, 2_000)
      assert view |> element("#champion-pool-table") |> render() =~ "Syndra"
      assert render(view) =~ "wenige Spiele"
      refute has_element?(view, "#champion-pool-table-hidden")
    end

    test "filter form patches the URL and filters before the evaluation", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=matchups")
      render_async(view, 2_000)

      view
      |> element("#insights-filters")
      |> render_change(%{
        "champion" => "Syndra",
        "role" => "",
        "period" => "all",
        "min" => "1",
        "q" => ""
      })

      assert_patch(view, @encoded <> "?champion=Syndra&min=1&tab=matchups")

      table = view |> element("#matchups-table") |> render()
      assert table =~ "Syndra"
      refute table =~ "Ahri"
      assert has_element?(view, "#insights-filters option[value=Syndra][selected]")
    end

    test "role filter and search", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=champions&min=1&role=UTILITY")
      render_async(view, 2_000)
      table = view |> element("#champion-pool-table") |> render()
      assert table =~ "Lux"
      refute table =~ "Ahri"

      {:ok, view, _html} = live(conn, @path <> "?tab=champions&min=1&q=SYN")
      render_async(view, 2_000)
      table = view |> element("#champion-pool-table") |> render()
      assert table =~ "Syndra"
      refute table =~ "Ahri"
    end

    test "filters without matching games show a hint", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?role=TOP")
      render_async(view, 2_000)
      assert has_element?(view, "#insights-no-games")
      assert has_element?(view, "#insights-tabs")
    end

    test "pick helper: enemy search filters, selects by click and Enter, updates the helper", %{
      conn: conn
    } do
      MatchStoreMemory.put_games([
        player_game(6, opponent_champion_name: "FiddleSticks"),
        player_game(7, opponent_champion_name: "FiddleSticks")
      ])

      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)

      # Riot- und Data-Dragon-Schreibweise ergeben einen Eintrag, mit Data-Dragon-Icon.
      view |> element("#pick-enemy-form") |> render_change(%{"q" => "fiddle"})
      assert has_element?(view, "#pick-enemy-list li", "Fiddlesticks")
      refute render(view) =~ "Fiddle Sticks"
      assert has_element?(view, ~s|#pick-enemy-option-Fiddlesticks img[src$="/Fiddlesticks.png"]|)

      assert view |> element("#pick-enemy-list") |> render() |> String.split("<li") |> length() ==
               2

      # Escape schließt, Pfeil runter öffnet wieder.
      view |> element("#pick-enemy-input-0") |> render_keydown(%{"key" => "Escape"})
      refute has_element?(view, "#pick-enemy-list")
      view |> element("#pick-enemy-input-0") |> render_keydown(%{"key" => "ArrowDown"})
      assert has_element?(view, "#pick-enemy-option-Fiddlesticks[aria-selected=true]")

      # Klick wählt aus und aktualisiert den Pick-Helfer.
      view |> element("#pick-enemy-option-Fiddlesticks") |> render_click()
      render_async(view, 2_000)
      assert has_element?(view, "#pick-enemy[data-selected=Fiddlesticks]")
      assert has_element?(view, "#pick-result")
      refute has_element?(view, "#pick-enemy-list")
      assert has_element?(view, ~s|#pick-enemy-input-1[placeholder="Fiddlesticks"]|)

      # Tastatur: tippen, Pfeil runter auf den 2. Treffer, Enter übernimmt ihn.
      view |> element("#pick-enemy-form") |> render_change(%{"q" => "a"})
      assert has_element?(view, "#pick-enemy-list li:first-child[data-champion=Akali]")
      second = view |> element("#pick-enemy-list li:nth-child(2)") |> render()
      [_, second_id] = Regex.run(~r/data-champion="([^"]+)"/, second)

      view |> element("#pick-enemy-input-1") |> render_keydown(%{"key" => "ArrowDown"})
      view |> element("#pick-enemy-form") |> render_submit(%{"q" => "a"})
      render_async(view, 2_000)
      assert has_element?(view, "#pick-enemy[data-selected=#{second_id}]")

      # Rollenwechsel behält den Gegner.
      view |> element("#pick-form") |> render_change(%{"role" => "TOP"})
      render_async(view, 2_000)
      assert has_element?(view, "#pick-enemy[data-selected=#{second_id}]")
      assert has_element?(view, "#pick-result[data-role=TOP]")

      # Auswahl entfernen leert den Pick-Helfer.
      view |> element("#pick-enemy-clear") |> render_click()
      refute has_element?(view, "#pick-result")
      refute has_element?(view, "#pick-enemy[data-selected]")
    end

    test "pick helper: pool blended with the meta and strong counters", %{conn: conn} do
      fill_summary(10)

      ingest_rows([
        champion_stat("Zed", "MIDDLE", 300, 150),
        matchup_stat("Ahri", "MIDDLE", "Zed", 380, 198),
        matchup_stat("Galio", "MIDDLE", "Zed", 412, 231)
      ])

      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)

      view |> element("#pick-form") |> render_change(%{"enemy" => "Zed", "role" => ""})
      render_async(view, 2_000)

      assert has_element?(view, "#pick-result[data-role=MIDDLE]")
      assert render(view) =~ "häufigste Meta-Rolle von Zed"
      refute has_element?(view, "#pick-no-meta")

      pool = view |> element("#pick-suggestions") |> render()
      assert pool =~ "Ahri"
      assert pool =~ "Syndra"
      assert pool =~ "≈"
      assert pool =~ "du 2/1 · Meta 52 % (380)"
      assert has_element?(view, "#pick-suggestions li:first-child[data-champion=Ahri]")

      counters = view |> element("#pick-counters") |> render()
      assert counters =~ "Galio"
      assert counters =~ "vs. Zed"
      assert counters =~ "56 %"
      assert counters =~ "(412 Spiele)"
      assert counters =~ "du: 0 Spiele"
      refute counters =~ "Ahri"

      view |> element("#pick-form") |> render_change(%{"enemy" => "Zed", "role" => "TOP"})
      render_async(view, 2_000)
      assert has_element?(view, "#pick-empty")
      assert has_element?(view, "#pick-no-meta")
    end

    test "pick helper: reasons per suggestion and an expandable matchup card", %{conn: conn} do
      NotesStoreMemory.reset()

      {:ok, _} =
        NotesStoreMemory.put_note(%Note{
          puuid: "PUUID-ME",
          champion: "Ahri",
          opponent: "Zed",
          text: "Nach Zeds W ausweichen"
        })

      fill_summary(10)

      ingest_rows([
        champion_stat("Zed", "MIDDLE", 300, 150),
        matchup_stat("Ahri", "MIDDLE", "Zed", 380, 198),
        matchup_stat("Galio", "MIDDLE", "Zed", 412, 231)
      ])

      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)
      view |> element("#pick-form") |> render_change(%{"enemy" => "Zed", "role" => ""})
      render_async(view, 2_000)

      assert view |> element("#pick-suggestions li[data-champion=Ahri] .pick-reasons") |> render() =~
               "Deine Bilanz gegen Zed: 2/1 (67 %) – plus Meta 52 % aus 380 Spielen."

      assert view |> element("#pick-counters li[data-champion=Galio] .pick-reasons") |> render() =~
               "Meta-Konter: 56 % aus 412 Spielen gegen Zed – du hast ihn noch nie gespielt"

      refute has_element?(view, "#pick-card-pool-Ahri-card")
      view |> element("#pick-card-pool-Ahri [role=button]") |> render_click()
      render_async(view, 2_000)

      assert has_element?(view, "#pick-card-pool-Ahri[data-open=true]")
      card = view |> element("#pick-card-pool-Ahri-card") |> render()
      assert card =~ "Ahri vs. Zed – warum?"
      assert card =~ "Nach Zeds W ausweichen"
      assert card =~ "Letzte Spiele im Matchup"

      assert has_element?(
               view,
               ~s|#pick-card-pool-Ahri-card-note a[href="/summoners/euw1/Faker%20Fan-EUW/notes?champion=Ahri&opponent=Zed"]|,
               "Notiz bearbeiten"
             )

      assert has_element?(
               view,
               ~s|#pick-card-pool-Ahri-card-games a[href="/summoners/euw1/Faker%20Fan-EUW/games/EUW1_3"]|
             )

      view |> element("#pick-card-counter-Galio [role=button]") |> render_click()
      render_async(view, 2_000)
      counter_card = view |> element("#pick-card-counter-Galio-card") |> render()
      assert counter_card =~ "Meta-Konter"
      assert counter_card =~ "Noch kein Spiel in diesem Matchup."
      assert counter_card =~ "Notiz anlegen"

      view |> element("#pick-card-pool-Ahri [role=button]") |> render_click()
      refute has_element?(view, "#pick-card-pool-Ahri-card")
    end

    test "pick helper without an opponent shows the safest blind picks", %{conn: conn} do
      fill_summary(10)

      ingest_rows([
        champion_stat("Zed", "MIDDLE", 300, 150),
        matchup_stat("Ahri", "MIDDLE", "Zed", 380, 198),
        matchup_stat("Syndra", "MIDDLE", "Zed", 200, 90)
      ])

      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)
      render_async(view, 2_000)

      # Hauptrolle Mid; Zed = (3 + 20) / 24 = 96 %, Akali = 1 / 24 = 4 %
      assert has_element?(view, "#blind-safe-picks[data-role=MIDDLE]", "Sicherste Blind-Picks")
      assert has_element?(view, "#blind-safe-picks", "(deine Hauptrolle)")

      assert has_element?(
               view,
               "#blind-safe-prediction",
               "Wahrscheinlich gegen dich: Zed 96 %, Akali 4 %"
             )

      assert has_element?(view, ~s|#blind-safe-picks li:first-child[data-champion="Ahri"]|)
      assert has_element?(view, ~s|#blind-safe-picks li[data-champion="Syndra"]|, "Ø")

      # Karten: schlechtestes Duell kurz mit Gegner, die lange Begründung nur im Tooltip.
      assert has_element?(
               view,
               ~s|#blind-safe-picks li[data-champion="Ahri"] .blind-worst|,
               "schlechtestes Duell"
             )

      refute has_element?(view, "#blind-safe-picks li", "häufigsten Mid-Gegner")

      # Übersicht als schmale Leiste: Kennzahlen, Erklärung der vorsichtigen Winrate als Tooltip.
      assert has_element?(view, "section#overview", "Spiele")
      assert has_element?(view, "section#overview [title^='Vorsichtige Winrate:']")

      # Gegner gewählt → Matchup-Ranking, kein Blind-Pick.
      view |> element("#pick-form") |> render_change(%{"enemy" => "Zed", "role" => ""})
      render_async(view, 2_000)
      refute has_element?(view, "#blind-safe-picks")
      assert has_element?(view, "#pick-suggestions")

      # Gegner wieder leer, Rolle Support → Blind-Picks für Support.
      view |> element("#pick-form") |> render_change(%{"enemy" => "", "role" => "UTILITY"})
      render_async(view, 2_000)
      assert has_element?(view, "#blind-safe-picks[data-role=UTILITY]")
      assert has_element?(view, ~s|#blind-safe-picks li[data-champion="Lux"]|)
    end

    test "pick helper without meta data uses own games only, with a hint", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)

      view |> element("#pick-form") |> render_change(%{"enemy" => "Zed", "role" => ""})
      render_async(view, 2_000)

      assert has_element?(view, "#pick-no-meta")
      assert has_element?(view, "#pick-result[data-role=MIDDLE]")
      assert view |> element("#pick-suggestions") |> render() =~ "du 2/1 · Meta –"
      refute has_element?(view, "#pick-counters")
    end
  end

  describe "many champions" do
    setup do
      champions = ~w(Ahri Annie Brand Corki Diana Ekko Fizz Galio Kassadin Lux Syndra Viktor Zoe)

      games =
        champions
        |> Enum.with_index(1)
        |> Enum.map(fn {champion, n} -> player_game(n, champion_name: champion) end)

      old = player_game(99, champion_name: "Garen", patch: "15.1")
      MatchStoreMemory.put_games([old | games])
      :ok
    end

    test "long tables show the top 10 and can be expanded", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=champions&min=1")
      render_async(view, 2_000)

      rows = fn ->
        view
        |> render()
        |> LazyHTML.from_document()
        |> LazyHTML.query("#champion-pool-table tbody tr")
        |> Enum.count()
      end

      assert rows.() == 10
      assert view |> element("#champion-pool-table-toggle") |> render() =~ "+4 weitere anzeigen"

      view |> element("#champion-pool-table-toggle") |> render_click()
      assert rows.() == 14
      assert view |> element("#champion-pool-table-toggle") |> render() =~ "Weniger anzeigen"

      view |> element("#champion-pool-table-toggle") |> render_click()
      assert rows.() == 10
    end

    test "current patch period drops older patches", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=champions&min=1&period=patch")
      render_async(view, 2_000)

      refute view |> element("#champion-pool-table") |> render() =~ "Garen"
      assert has_element?(view, "#insights-filters option[value=patch][selected]")
    end
  end

  describe "learning curve" do
    setup do
      # Yasuo: Spiel 1–10 nur 4 und 8 gewonnen, danach S S S N; Ahri: abwechselnd (Gesamtschnitt).
      yasuo =
        Enum.map(1..10, &(&1 in [4, 8])) ++
          (Stream.cycle([true, true, true, false]) |> Enum.take(20))

      ahri = Stream.cycle([true, false]) |> Enum.take(40)

      MatchStoreMemory.put_games(
        Enum.map(Enum.with_index(yasuo, 1), fn {win, n} ->
          player_game(n, champion_name: "Yasuo", win: win, team_position: "TOP")
        end) ++
          Enum.map(Enum.with_index(ahri, 1), fn {win, n} -> player_game(100 + n, win: win) end)
      )

      :ok
    end

    test "champions tab shows the learning curve per champion", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=champions")
      render_async(view, 2_000)

      assert has_element?(view, "#learning-curve-summary")
      assert has_element?(view, "#learning-curve-compare")
      assert has_element?(view, "#learning-curve-yasuo[data-status=settled]")
      assert has_element?(view, "#learning-curve-ahri")

      assert view |> element("#learning-curve-yasuo-text") |> render() =~
               "stieg deine Winrate von 20 % (Spiel 1–10) auf 70 % (ab Spiel 21) – eingespielt nach ca. 11 Spielen."

      assert has_element?(view, "#learning-curve-yasuo-chart polyline")
      table = view |> element("#learning-curve-yasuo-table") |> render()
      assert table =~ "Spiel 1–3"
      assert table =~ "Spiel 21–35"
    end

    test "global filters select the games", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?tab=champions&role=TOP")
      render_async(view, 2_000)

      assert has_element?(view, "#learning-curve-yasuo")
      refute has_element?(view, "#learning-curve-ahri")

      {:ok, view, _html} = live(conn, @path <> "?tab=champions&champion=Ahri")
      render_async(view, 2_000)

      refute has_element?(view, "#learning-curve-yasuo")
      assert has_element?(view, "#learning-curve-ahri")
    end

    test "overview has a learning curve summary tile", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_async(view, 2_000)

      tile = view |> element("#summary-learning_curve") |> render()
      assert tile =~ "Lernkurve"
      assert tile =~ "Am schnellsten eingespielt: Yasuo (nach ca. 11 Spielen)"
      assert has_element?(view, ~s|#summary-learning_curve[href="#{@encoded}?tab=champions"]|)
    end
  end

  test "learning curve with few games shows neutral texts", %{conn: conn} do
    MatchStoreMemory.put_games([player_game(1), player_game(2), player_game(3, win: false)])

    {:ok, view, _html} = live(conn, @path <> "?tab=champions")
    render_async(view, 2_000)

    assert view |> element("#learning-curve-ahri-text") |> render() =~
             "Zu wenige Spiele mit Ahri für eine Lernkurve"

    assert has_element?(view, "#learning-curve-ahri-chart-empty")
    assert view |> element("#learning-curve-compare") |> render() =~ "Zu wenige Spiele"
  end
end
