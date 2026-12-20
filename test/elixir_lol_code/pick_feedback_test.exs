defmodule ElixirLolCode.PickFeedbackTest do
  # Globale Memory-Stores → nicht async.
  use ExUnit.Case, async: false

  import ElixirLolCode.InsightsFactory, only: [game: 1]

  alias ElixirLolCode.Adapters.{MatchStoreMemory, PickSnapshotStoreMemory}
  alias ElixirLolCode.ChampSelect.{Advice, Session, Suggestion}
  alias ElixirLolCode.PickFeedback
  alias ElixirLolCode.PickFeedback.{Report, Snapshot}

  @puuid "PUUID-ME"
  @now ~U[2026-12-20 18:00:00.000000Z]

  setup do
    MatchStoreMemory.reset()
    PickSnapshotStoreMemory.reset()
    :ok
  end

  defp draft(attrs \\ []) do
    struct!(
      %Snapshot{
        puuid: nil,
        champion: "Ahri",
        opponent: "Zed",
        role: "MIDDLE",
        suggestions: [%{champion: "Ahri", score: 56.0, kind: :pool}],
        rank: 1,
        score: 56.0,
        kind: :pool
      },
      attrs
    )
  end

  defp stored, do: PickSnapshotStoreMemory.list_snapshots(@puuid, [])

  describe "record/3" do
    test "stores with player and lock time; the same champ select is replaced" do
      assert {:ok, %Snapshot{id: id, puuid: @puuid, locked_at: @now}} =
               PickFeedback.record(@puuid, draft(), @now)

      # zweite offene Seite / Neuladen / Dodge innerhalb von 10 Minuten → ersetzt
      later = DateTime.add(@now, 120)

      assert {:ok, %Snapshot{id: ^id}} =
               PickFeedback.record(@puuid, draft(champion: "Lux"), later)

      assert [%Snapshot{champion: "Lux", locked_at: ^later}] = stored()

      # nächste Champion-Auswahl
      next = DateTime.add(@now, 3600)
      assert {:ok, %Snapshot{id: new_id}} = PickFeedback.record(@puuid, draft(), next)
      assert new_id != id
      assert length(stored()) == 2
    end
  end

  describe "track/4" do
    test "writes one snapshot in the background when the own pick is locked" do
      advice = %Advice{
        role: "MIDDLE",
        opponent: "Zed",
        picks: [%Suggestion{champion: "Ahri", win_rate: nil, basis: :matchup, score: 55.0}]
      }

      session = %Session{role: "MIDDLE", my_champion: "Ahri", locked?: true}

      tracker = PickFeedback.track(PickFeedback.tracker(), session, advice, @puuid)
      assert tracker.recorded?
      assert PickFeedback.track(tracker, session, advice, @puuid) == tracker

      assert [%Snapshot{champion: "Ahri", rank: 1, score: 55.0}] = wait_for_snapshots(1)
    end
  end

  describe "report/1 and game_line/2" do
    test "assigns stored games and evaluates them" do
      {:ok, _} = PickFeedback.record(@puuid, draft(), @now)

      {:ok, _} =
        PickFeedback.record(
          @puuid,
          draft(champion: "Viktor", rank: nil, score: nil, kind: nil),
          DateTime.add(@now, 7200)
        )

      MatchStoreMemory.put_games([
        game(
          puuid: @puuid,
          match_id: "EUW1_F",
          champion_name: "Ahri",
          started_at: DateTime.add(@now, 200)
        ),
        game(
          puuid: @puuid,
          match_id: "EUW1_O",
          champion_name: "Viktor",
          win: false,
          started_at: DateTime.add(@now, 7400)
        ),
        game(
          puuid: @puuid,
          match_id: "EUW1_X",
          champion_name: "Ahri",
          started_at: DateTime.add(@now, -9000)
        )
      ])

      assert %Report{snapshots: 2, games: 2} = report = PickFeedback.report(@puuid)
      assert Enum.find(report.groups, &(&1.key == :top1)).stat.games == 1
      assert Enum.find(report.groups, &(&1.key == :own)).stat.games == 1

      assert %{followed?: true, text: "Du bist dem Picker gefolgt (Rang 1, Score 56 %)"} =
               PickFeedback.game_line(@puuid, "EUW1_F")

      assert %{followed?: false} = PickFeedback.game_line(@puuid, "EUW1_O")
      assert PickFeedback.game_line(@puuid, "EUW1_X") == nil
    end

    test "without snapshots" do
      assert %Report{snapshots: 0, games: 0} = PickFeedback.report(@puuid)
      assert PickFeedback.game_line(@puuid, "EUW1_F") == nil
    end
  end

  defp wait_for_snapshots(n, tries \\ 50) do
    case stored() do
      list when length(list) >= n or tries == 0 ->
        list

      _ ->
        Process.sleep(20)
        wait_for_snapshots(n, tries - 1)
    end
  end
end
