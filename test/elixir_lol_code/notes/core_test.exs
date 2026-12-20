defmodule ElixirLolCode.Notes.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Notes.{Core, Note}

  @now ~U[2026-12-19 12:00:00.000000Z]
  @names %{"Yasuo" => "Yasuo", "Veigar" => "Veigar", "MonkeyKing" => "Wukong", "Zed" => "Zed"}

  defp note(champion, opponent, attrs \\ []) do
    struct!(%Note{puuid: "P", champion: champion, opponent: opponent, text: "t"}, attrs)
  end

  describe "build/4" do
    test "matchup note with trimmed text and blank champions as nil" do
      assert {:ok, %Note{} = note} =
               Core.build(
                 %{
                   "champion" => "Yasuo",
                   "opponent" => "Veigar",
                   "text" => "  Käfig abwarten\r\nerst nach E  "
                 },
                 "P",
                 @now,
                 @names
               )

      assert note.champion == "Yasuo"
      assert note.opponent == "Veigar"
      assert note.text == "Käfig abwarten\nerst nach E"
      assert note.updated_at == @now
      assert note.id == nil

      assert {:ok, %Note{champion: nil, opponent: "Veigar"}} =
               Core.build(
                 %{"champion" => "", "opponent" => "Veigar", "text" => "x"},
                 "P",
                 @now,
                 @names
               )

      assert {:ok, %Note{champion: "Yasuo", opponent: nil}} =
               Core.build(%{champion: "Yasuo", text: "x"}, "P", @now, @names)
    end

    test "errors" do
      assert {:error, :no_champion} = Core.build(%{"text" => "x"}, "P", @now, @names)

      assert {:error, :empty_text} =
               Core.build(%{"champion" => "Yasuo", "text" => "   "}, "P", @now, @names)

      assert {:error, :too_long} =
               Core.build(
                 %{"champion" => "Yasuo", "text" => String.duplicate("ä", 2_001)},
                 "P",
                 @now,
                 @names
               )

      assert {:ok, _} =
               Core.build(
                 %{"champion" => "Yasuo", "text" => String.duplicate("ä", 2_000)},
                 "P",
                 @now,
                 @names
               )

      assert {:error, :unknown_champion} =
               Core.build(%{"opponent" => "Gibtsnicht", "text" => "x"}, "P", @now, @names)

      assert {:error, :invalid_puuid} =
               Core.build(%{"champion" => "Yasuo", "text" => "x"}, "", @now, @names)
    end

    test "without Data Dragon names any champion id is accepted" do
      assert {:ok, %Note{opponent: "Neu"}} =
               Core.build(%{"opponent" => "Neu", "text" => "x"}, "P", @now, %{})
    end
  end

  test "kind/1" do
    assert Core.kind(note("Yasuo", "Veigar")) == :matchup
    assert Core.kind(note(nil, "Veigar")) == :opponent
    assert Core.kind(note("Yasuo", nil)) == :champion
  end

  describe "for_matchup/3" do
    setup do
      notes = [
        note("Yasuo", nil, text: "Yasuo allgemein"),
        note("Yasuo", "Zed", text: "anderes Matchup"),
        note(nil, "Veigar", text: "Veigar allgemein"),
        note("Yasuo", "Veigar", text: "exakt"),
        note("Zed", nil, text: "Zed allgemein")
      ]

      %{notes: notes}
    end

    test "exact matchup > opponent general > own champion general", %{notes: notes} do
      assert notes |> Core.for_matchup("Yasuo", "Veigar") |> Enum.map(& &1.text) ==
               ["exakt", "Veigar allgemein", "Yasuo allgemein"]
    end

    test "unknown opponent → only the own champion note", %{notes: notes} do
      assert notes |> Core.for_matchup("Yasuo", nil) |> Enum.map(& &1.text) == ["Yasuo allgemein"]
      assert notes |> Core.for_matchup("Yasuo", "") |> Enum.map(& &1.text) == ["Yasuo allgemein"]
    end

    test "unknown own champion → only the general opponent note", %{notes: notes} do
      assert notes |> Core.for_matchup(nil, "Veigar") |> Enum.map(& &1.text) == [
               "Veigar allgemein"
             ]
    end

    test "missing pieces are skipped", %{notes: notes} do
      assert notes |> Core.for_matchup("Zed", "Veigar") |> Enum.map(& &1.text) ==
               ["Veigar allgemein", "Zed allgemein"]

      assert Core.for_matchup(notes, nil, nil) == []
      assert Core.for_matchup([], "Yasuo", "Veigar") == []
    end
  end

  test "find/3, filter/2, champions/1, matchup_index/1" do
    notes = [note("Yasuo", "Veigar", text: "a"), note(nil, "Zed", text: "b"), note("Ahri", nil)]

    assert %Note{text: "a"} = Core.find(notes, "Yasuo", "Veigar")
    assert %Note{text: "b"} = Core.find(notes, "", "Zed")
    assert Core.find(notes, "Yasuo", "Zed") == nil

    assert notes |> Core.filter("Zed") |> Enum.map(& &1.text) == ["b"]
    assert notes |> Core.filter("Yasuo") |> Enum.map(& &1.text) == ["a"]
    assert Core.filter(notes, "") == notes

    assert Core.champions(notes) == ["Ahri", "Veigar", "Yasuo", "Zed"]
    assert Core.matchup_index(notes) == %{{"Yasuo", "Veigar"} => "a"}
  end

  test "lookups ignore Riot's spelling (FiddleSticks) and the index uses Data Dragon ids" do
    notes = [note("Yasuo", "Fiddlesticks", text: "a"), note("FiddleSticks", nil, text: "b")]

    assert %Note{text: "a"} = Core.find(notes, "Yasuo", "FiddleSticks")
    assert %Note{text: "b"} = Core.find(notes, "Fiddlesticks", nil)
    assert notes |> Core.filter("FIDDLESTICKS") |> Enum.map(& &1.text) == ["a", "b"]
    assert [%Note{text: "a"}] = Core.for_matchup(notes, "Yasuo", "FiddleSticks")

    assert Core.matchup_index([note("Yasuo", "FiddleSticks", text: "c")]) ==
             %{{"Yasuo", "Fiddlesticks"} => "c"}

    names = Map.put(@names, "Fiddlesticks", "Fiddlesticks")
    attrs = %{"champion" => "Yasuo", "opponent" => "FiddleSticks", "text" => "x"}
    assert {:ok, %Note{opponent: "Fiddlesticks"}} = Core.build(attrs, "P", @now, names)
  end

  test "sort/1 newest first" do
    old = note("A", nil, id: 1, updated_at: ~U[2026-12-01 00:00:00Z])
    new = note("B", nil, id: 2, updated_at: ~U[2026-12-02 00:00:00Z])
    same = note("C", nil, id: 3, updated_at: ~U[2026-12-02 00:00:00Z])

    assert Core.sort([old, new, same]) |> Enum.map(& &1.id) == [3, 2, 1]
  end

  test "title/2 uses display names" do
    assert Core.title(note("MonkeyKing", "Veigar"), @names) == "Wukong vs. Veigar"
    assert Core.title(note(nil, "Veigar"), @names) == "Gegen Veigar (allgemein)"
    assert Core.title(note("MonkeyKing", nil), @names) == "Wukong (allgemein)"
    assert Core.title(note("XinZhao", nil), %{}) == "Xin Zhao (allgemein)"
  end

  test "edit_key/2" do
    assert Core.edit_key("Yasuo", "Veigar") == {"Yasuo", "Veigar"}
    assert Core.edit_key("Yasuo", nil) == {"Yasuo", nil}
    assert Core.edit_key("", "Veigar") == {nil, "Veigar"}
    assert Core.edit_key(nil, "") == nil
  end

  test "obsolete_id/2" do
    assert Core.obsolete_id(nil, note("A", nil, id: 1)) == nil
    assert Core.obsolete_id(1, note("A", nil, id: 1)) == nil
    assert Core.obsolete_id(1, note("B", nil, id: 2)) == 1
  end

  test "quick_picks/2 counts champions and opponents without remakes" do
    alias ElixirLolCode.Matches.PlayerGame

    games =
      for {c, o, remake} <- [
            {"Ahri", "Zed", false},
            {"Ahri", "Zed", false},
            {"Lux", "Veigar", false},
            {"Lux", nil, false},
            {"Zed", "Veigar", true},
            {"Zed", "Veigar", true},
            {"Zed", "Veigar", true}
          ] do
        %PlayerGame{
          match_id: "M",
          puuid: "P",
          champion_name: c,
          opponent_champion_name: o,
          remake: remake
        }
      end

    assert Core.quick_picks(games) == %{champions: ["Ahri", "Lux"], opponents: ["Zed", "Veigar"]}
    assert Core.quick_picks(games, 1) == %{champions: ["Ahri"], opponents: ["Zed"]}
    assert Core.quick_picks([]) == %{champions: [], opponents: []}
  end

  test "live_matchup/2" do
    # Nur Live-Client (Zweitbildschirm)
    assert Core.live_matchup({"Ahri", "Zed"}, nil) == {"Ahri", "Zed"}
    assert Core.live_matchup(nil, nil) == {nil, nil}
    # Spectator allein
    assert Core.live_matchup(nil, {"Ahri", "Lux"}) == {"Ahri", "Lux"}
    # Gleicher Champion → Gegner aus dem Client (Rolle) schlägt die Heuristik
    assert Core.live_matchup({"Ahri", "Zed"}, {"Ahri", "Lux"}) == {"Ahri", "Zed"}
    assert Core.live_matchup({"Ahri", nil}, {"Ahri", "Lux"}) == {"Ahri", "Lux"}
    # Am PC spielt jemand anderes → Spectator gilt
    assert Core.live_matchup({"Garen", "Zed"}, {"Ahri", "Lux"}) == {"Ahri", "Lux"}
  end

  test "max_length/0" do
    assert Core.max_length() == 2_000
  end
end
