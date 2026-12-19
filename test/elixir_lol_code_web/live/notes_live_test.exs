defmodule ElixirLolCodeWeb.NotesLiveTest do
  # Globale Memory-Stores → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Adapters.{MatchStoreMemory, NotesStoreMemory}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Notes

  @puuid "PUUID-ME"
  @page "/summoners/euw1/Faker%20Fan-EUW/notes"

  setup do
    MatchStoreMemory.reset()
    NotesStoreMemory.reset()

    {:ok, _} =
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{
        puuid: @puuid,
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1"
      })

    MatchStoreMemory.put_games([
      game(puuid: @puuid, champion_name: "Ahri", opponent_champion_name: "Zed"),
      game(puuid: @puuid, champion_name: "Ahri", opponent_champion_name: "Zed"),
      game(puuid: @puuid, champion_name: "Lux", opponent_champion_name: "MonkeyKing")
    ])

    on_exit(fn ->
      MatchStoreMemory.reset()
      NotesStoreMemory.reset()
    end)
  end

  test "empty page, nav entry and quick picks", %{conn: conn} do
    {:ok, view, _html} = live(conn, @page)

    assert has_element?(view, "#notes-empty")
    assert has_element?(view, ~s|#nav-notes[aria-current="page"]|, "Notizen")

    view |> element("#notes-new") |> render_click()
    assert has_element?(view, "#note-form-panel", "Neue Notiz")
    assert has_element?(view, ~s|#note-champion-pick-Ahri img[alt="Ahri"]|)
    assert has_element?(view, ~s|#note-opponent-pick-Zed|)
    assert has_element?(view, ~s|#note-opponent-pick-MonkeyKing img[alt="Wukong"]|)
  end

  test "create a matchup note with quick picks", %{conn: conn} do
    {:ok, view, _html} = live(conn, @page)

    view |> element("#notes-new") |> render_click()
    view |> element("#note-champion-pick-Ahri") |> render_click()
    view |> element("#note-opponent-pick-Zed") |> render_click()
    assert has_element?(view, ~s|#note-champion-field img[alt="Ahri"]|)

    view
    |> form("#note-form", note: %{champion: "Ahri", opponent: "Zed", text: "Ult abwarten"})
    |> render_submit()

    refute has_element?(view, "#note-form-panel")
    assert [note] = Notes.list(@puuid)
    assert {note.champion, note.opponent, note.text} == {"Ahri", "Zed", "Ult abwarten"}
    assert has_element?(view, ~s|#note-#{note.id}[data-kind="matchup"]|, "Ahri vs. Zed")
    assert has_element?(view, "#note-#{note.id}", "Ult abwarten")
  end

  test "validation errors are shown", %{conn: conn} do
    {:ok, view, _html} = live(conn, @page)
    view |> element("#notes-new") |> render_click()

    view |> form("#note-form", note: %{champion: "", opponent: "", text: "x"}) |> render_submit()
    assert has_element?(view, "#note-form-error", "mindestens einen Champion")

    view |> form("#note-form", note: %{champion: "Ahri", text: "  "}) |> render_submit()
    assert has_element?(view, "#note-form-error", "Text")
    assert Notes.list(@puuid) == []
  end

  test "edit, filter and delete with confirmation", %{conn: conn} do
    {:ok, a} = Notes.save(@puuid, %{"champion" => "Ahri", "text" => "Ahri allgemein"})
    {:ok, z} = Notes.save(@puuid, %{"opponent" => "Zed", "text" => "Zed allgemein"})

    {:ok, view, _html} = live(conn, @page)
    assert has_element?(view, "#note-#{a.id}", "Ahri (allgemein)")
    assert has_element?(view, "#note-#{z.id}", "Gegen Zed (allgemein)")

    # Filter
    view |> form("#notes-filter", filter: "Zed") |> render_change()
    assert_patch(view, @page <> "?filter=Zed")
    refute has_element?(view, "#note-#{a.id}")
    assert has_element?(view, "#note-#{z.id}")

    # Bearbeiten
    view |> element("#note-#{z.id}-edit") |> render_click()
    assert has_element?(view, "#note-form-panel", "Notiz bearbeiten")
    assert has_element?(view, "#note-text", "Zed allgemein")

    view
    |> form("#note-form", note: %{champion: "", opponent: "Zed", text: "neu"})
    |> render_submit()

    assert [%{id: id, text: "neu"}, _] = Notes.list(@puuid)
    assert id == z.id

    # Löschen nur nach Bestätigung
    view |> element("#note-#{z.id}-delete") |> render_click()
    assert length(Notes.list(@puuid)) == 2
    view |> element("#note-#{z.id}-delete-confirm") |> render_click()
    a_id = a.id
    assert [%{id: ^a_id}] = Notes.list(@puuid)
    refute has_element?(view, "#note-#{z.id}")
  end

  test "changing champions of an edited note moves it", %{conn: conn} do
    {:ok, a} = Notes.save(@puuid, %{"champion" => "Ahri", "text" => "wandert"})
    {:ok, view, _html} = live(conn, @page)

    view |> element("#note-#{a.id}-edit") |> render_click()

    view
    |> form("#note-form", note: %{champion: "Lux", opponent: "", text: "wandert"})
    |> render_submit()

    assert [%{champion: "Lux", text: "wandert"}] = Notes.list(@puuid)
  end

  test "link from insights opens the form for the matchup, existing text is loaded", %{conn: conn} do
    {:ok, view, _html} = live(conn, @page <> "?champion=Ahri&opponent=Zed")
    assert has_element?(view, "#note-form-panel", "Neue Notiz")
    assert has_element?(view, ~s|#note-champion option[value="Ahri"][selected]|)
    assert has_element?(view, ~s|#note-opponent option[value="Zed"][selected]|)

    {:ok, _} = Notes.save(@puuid, %{"champion" => "Ahri", "opponent" => "Zed", "text" => "da"})
    {:ok, view, _html} = live(conn, @page <> "?champion=Ahri&opponent=Zed")
    assert has_element?(view, "#note-form-panel", "Notiz bearbeiten")
    assert has_element?(view, "#note-text", "da")
  end

  test "choosing champions of an existing note loads its text", %{conn: conn} do
    {:ok, _} = Notes.save(@puuid, %{"opponent" => "Zed", "text" => "Zed-Text"})
    {:ok, view, _html} = live(conn, @page)

    view |> element("#notes-new") |> render_click()
    view |> element("#note-opponent-pick-Zed") |> render_click()
    assert has_element?(view, "#note-text", "Zed-Text")
    assert has_element?(view, "#note-form-panel", "Notiz bearbeiten")

    view |> element("#note-champion-pick-Ahri") |> render_click()
    refute has_element?(view, "#note-text", "Zed-Text")
  end

  test "untracked player", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Niemand-EUW/notes")
    assert has_element?(view, "#notes-error", "nicht getrackt")
  end
end
