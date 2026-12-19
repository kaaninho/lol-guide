defmodule ElixirLolCodeWeb.MatchupNotesLiveTest do
  @moduledoc "Eigene Matchup-Notizen in Champion-Auswahl, Live-Spiel und Zweitbildschirm."
  # Globale Fakes und Memory-Stores → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog
  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    ChampSelectFake,
    LaneStoreMemory,
    LiveClientFake,
    MatchStoreMemory,
    MetaStoreMemory,
    NotesStoreMemory
  }

  alias ElixirLolCode.{Meta, Notes, StaticData}
  alias ElixirLolCode.Matches.TrackedPlayer

  @puuid "PUUID-ME"

  setup do
    MatchStoreMemory.reset()
    LaneStoreMemory.reset()
    BuildStoreMemory.reset()
    MetaStoreMemory.reset()
    NotesStoreMemory.reset()
    ChampSelectFake.reset()
    LiveClientFake.reset()
    StaticData.clear_cache()
    Meta.clear_cache()

    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: @puuid,
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1"
      })

    on_exit(fn ->
      ChampSelectFake.reset()
      LiveClientFake.reset()
      NotesStoreMemory.reset()
      StaticData.clear_cache()
      Meta.clear_cache()
    end)
  end

  defp settle(view) do
    with_log(fn -> for _ <- 1..3, do: render_async(view, 2_000) end)
    view
  end

  defp poll(view) do
    send(view.pid, :item_advice_poll)
    settle(view)
  end

  # Lane-Gegner in der Champion-Auswahl: einziger Gegner mit Meta-Hauptrolle Mid (Zed).
  defp champ_select_with_opponent do
    fill_summary(30)

    ingest_rows([
      champion_stat("Zed", "MIDDLE", 300, 150),
      champion_stat("Jinx", "BOTTOM", 300, 150)
    ])

    ChampSelectFake.put_response({:ok, ChampSelectFake.fixture()})
  end

  defp notes(texts) do
    for {champion, opponent, text} <- texts do
      {:ok, note} =
        Notes.save(@puuid, %{"champion" => champion, "opponent" => opponent, "text" => text})

      note
    end
  end

  describe "champ select" do
    @page "/summoners/euw1/Faker%20Fan-EUW/champ-select"

    test "shows matchup, opponent and champion notes in that order", %{conn: conn} do
      notes([
        {"Ahri", nil, "Ahri: Powerspike Level 6"},
        {nil, "Zed", "Zed allgemein: Ult ausweichen"},
        {"Ahri", "Zed", "E erst nach seinem W"},
        {"Lux", "Zed", "nicht anzeigen"}
      ])

      champ_select_with_opponent()
      {:ok, view, _html} = live(conn, @page)
      settle(view)

      assert has_element?(
               view,
               ~s|#champ-select-notes[data-champion="Ahri"][data-opponent="Zed"]|
             )

      html = view |> element("#champ-select-notes") |> render()
      assert html =~ "E erst nach seinem W"
      assert html =~ "Zed allgemein"
      assert html =~ "Powerspike"
      refute html =~ "nicht anzeigen"

      assert position(html, "E erst nach") < position(html, "Zed allgemein")
      assert position(html, "Zed allgemein") < position(html, "Powerspike")

      assert has_element?(
               view,
               ~s|#champ-select-notes a[href="/summoners/euw1/Faker%20Fan-EUW/notes"]|
             )
    end

    test "edit the matchup note inline", %{conn: conn} do
      champ_select_with_opponent()
      {:ok, view, _html} = live(conn, @page)
      settle(view)

      assert has_element?(view, "#champ-select-notes-empty", "Ahri vs. Zed")

      view |> element("#champ-select-notes-edit") |> render_click()

      view
      |> form("#champ-select-notes-form", %{text: "Käfig abwarten"})
      |> render_submit()

      assert [%{champion: "Ahri", opponent: "Zed", text: "Käfig abwarten"}] = Notes.list(@puuid)
      assert has_element?(view, "#champ-select-notes", "Käfig abwarten")
      refute has_element?(view, "#champ-select-notes-form")

      # Leerer Text → Fehlermeldung, nichts geändert
      view |> element("#champ-select-notes-edit") |> render_click()
      view |> form("#champ-select-notes-form", %{text: " "}) |> render_submit()
      assert has_element?(view, "#champ-select-notes-error", "Text")

      # Löschen mit Bestätigung
      view |> element("#champ-select-notes-delete") |> render_click()
      assert length(Notes.list(@puuid)) == 1
      view |> element("#champ-select-notes-delete-confirm") |> render_click()
      assert Notes.list(@puuid) == []
      assert has_element?(view, "#champ-select-notes-empty")
    end

    test "without a known opponent only the own champion note is shown", %{conn: conn} do
      notes([{"Ahri", nil, "nur Ahri"}, {nil, "Zed", "Zed allgemein"}])

      raw = ChampSelectFake.fixture()
      raw = Map.put(raw, "theirTeam", [])
      ChampSelectFake.put_response({:ok, raw})

      {:ok, view, _html} = live(conn, @page)
      settle(view)

      assert has_element?(view, "#champ-select-notes", "nur Ahri")
      refute has_element?(view, "#champ-select-notes", "Zed allgemein")
    end
  end

  describe "live game page" do
    test "shows notes for the live matchup", %{conn: conn} do
      notes([{"Ahri", "Zed", "Live-Notiz Ahri gegen Zed"}, {"Ahri", nil, "Ahri allgemein"}])

      {:ok, view, _html} = live(conn, "/summoners/euw1/Faker Fan-EUW/live")
      settle(view)
      poll(view)

      assert has_element?(view, "#live-notes", "Live-Notiz Ahri gegen Zed")
      assert has_element?(view, "#live-notes", "Ahri allgemein")
    end
  end

  describe "second screen" do
    test "shows notes large and compact", %{conn: conn} do
      notes([{"Ahri", "Zed", "Zweitbildschirm-Notiz"}])

      {:ok, view, _html} = live(conn, "/summoners/euw1/Faker Fan-EUW/live/screen")
      poll(view)

      assert has_element?(view, ~s|#screen-notes[data-champion="Ahri"][data-opponent="Zed"]|)
      assert has_element?(view, "#screen-notes .text-2xl", "Zweitbildschirm-Notiz")
    end

    test "nothing while waiting for the game", %{conn: conn} do
      notes([{"Ahri", "Zed", "Zweitbildschirm-Notiz"}])
      LiveClientFake.put_response({:error, :not_in_game})

      {:ok, view, _html} = live(conn, "/summoners/euw1/Faker Fan-EUW/live/screen")
      poll(view)

      refute has_element?(view, "#screen-notes")
    end
  end

  describe "insights matchup rows" do
    test "note icon with tooltip, otherwise a link to create one", %{conn: conn} do
      import ElixirLolCode.InsightsUiFixtures

      MatchStoreMemory.put_games([
        player_game(1, champion_name: "Ahri", opponent_champion_name: "Zed"),
        player_game(2, champion_name: "Lux", opponent_champion_name: "Zed")
      ])

      notes([{"Ahri", "Zed", "Käfig abwarten"}])

      {:ok, view, _html} =
        live(conn, "/summoners/euw1/Faker Fan-EUW/insights?tab=matchups&min=1")

      render_async(view, 2_000)

      assert has_element?(
               view,
               ~s|#matchups-table a.matchup-note[data-has-note="true"][title="Käfig abwarten"]| <>
                 ~s|[href="/summoners/euw1/Faker%20Fan-EUW/notes?champion=Ahri&opponent=Zed"]|
             )

      assert has_element?(
               view,
               ~s|#matchups-table a.matchup-note[data-has-note="false"][title="Notiz anlegen"]| <>
                 ~s|[href$="notes?champion=Lux&opponent=Zed"]|
             )
    end
  end

  defp position(html, text) do
    {index, _} = :binary.match(html, text)
    index
  end
end
