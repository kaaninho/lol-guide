defmodule ElixirLolCode.Dashboard.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.Dashboard.{ChampionRow, Core, Form, Hint, Live}
  alias ElixirLolCode.Insights.{Report, Row}
  alias ElixirLolCode.LiveClient.{Player, Snapshot}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Meta.{ChampionView, Source}
  alias ElixirLolCode.MetaCrawl.Status, as: CrawlStatus
  alias ElixirLolCode.Sync.Status, as: SyncStatus

  defp tracked(puuid, name, tag, attrs \\ []) do
    struct!(%TrackedPlayer{puuid: puuid, game_name: name, tag_line: tag, platform: "euw1"}, attrs)
  end

  # Spiele neueste zuerst: `results` von neu nach alt
  defp games_from(results) do
    results
    |> Enum.with_index()
    |> Enum.map(fn {win, i} ->
      game(win: win, started_at: DateTime.add(~U[2026-12-01 20:00:00Z], -i * 3600, :second))
    end)
  end

  describe "default_player/3" do
    test "nil without tracked players" do
      assert Core.default_player([], %{riot_id: "kaaninho#EUW", platform: "euw1"}, %{}) == nil
    end

    test "prefers the configured riot id, case-insensitive" do
      players = [tracked("A", "Other", "EUW", auto_sync: true), tracked("B", "Kaaninho", "euw")]
      counts = %{"A" => 500, "B" => 1}

      assert %{puuid: "B"} =
               Core.default_player(players, %{riot_id: "kaaninho#EUW", platform: "euw1"}, counts)
    end

    test "the preferred player must be on the given platform" do
      players = [tracked("B", "kaaninho", "EUW")]

      assert %{puuid: "B"} =
               Core.default_player(players, %{riot_id: "kaaninho#EUW", platform: "na1"}, %{})

      # nur einer da → Fallback liefert ihn trotzdem; mit zwei Spielern greift die Regel
      players = [tracked("A", "x", "1", auto_sync: true) | players]

      assert %{puuid: "A"} =
               Core.default_player(players, %{riot_id: "kaaninho#EUW", platform: "na1"}, %{})
    end

    test "falls back to auto-sync players, then the most stored games" do
      players = [
        tracked("A", "a", "1"),
        tracked("B", "b", "1", auto_sync: true),
        tracked("C", "c", "1", auto_sync: true)
      ]

      counts = %{"A" => 900, "B" => 10, "C" => 20}
      assert %{puuid: "C"} = Core.default_player(players, nil, counts)

      no_auto = Enum.map(players, &%{&1 | auto_sync: false})
      assert %{puuid: "A"} = Core.default_player(no_auto, %{riot_id: "nobody#X"}, counts)
    end

    test "riot_id/1" do
      assert Core.riot_id(tracked("A", "Faker Fan", "EUW")) == "Faker Fan#EUW"
      assert Core.riot_id(tracked("A", "Faker Fan", nil)) == "Faker Fan"
    end
  end

  describe "form/1" do
    test "empty history" do
      assert %Form{recent_games: 0, recent_win_rate: nil, streak: nil, last_game: nil} =
               Core.form([])
    end

    test "win rate of the last 20 games, streak and last game, remakes excluded" do
      results = [true, true, true, false] ++ List.duplicate(false, 16) ++ [true, true]
      [newest | _] = games = games_from(results)
      remake = game(remake: true, started_at: ~U[2026-12-02 00:00:00Z], win: false)

      form = Core.form([remake | Enum.shuffle(games)])

      assert form.recent_games == 20
      assert form.recent_wins == 3
      assert form.recent_win_rate == 15.0
      assert form.total_games == 22
      assert form.streak == %{kind: :win, count: 3}
      assert form.last_game.win
      assert form.last_game.champion == "Ahri"
      assert form.last_game.ended_at == newest.ended_at
    end

    test "loss streak" do
      assert Core.streak(games_from([false, false, true])) == %{kind: :loss, count: 2}
      assert Core.streak(games_from([true])) == %{kind: :win, count: 1}
    end
  end

  describe "top_hint/1" do
    defp row(key, games, wins, label \\ "x") do
      %Row{key: key, label: label, games: games, wins: wins, win_rate: wins / games * 100}
    end

    test "nil for small samples" do
      assert Core.top_hint(%Report{games: 10, win_rate: 50.0}) == nil
    end

    test "picks the candidate with the largest gap" do
      report = %Report{
        games: 100,
        win_rate: 50.0,
        tilt: [row(0, 60, 33), row(2, 6, 1), row(3, 4, 1)],
        sessions: [row(1, 50, 26), row(4, 10, 4)],
        champion_pool: [row("Ahri", 30, 18, "Ahri"), row("Zed", 5, 5, "Zed")]
      }

      assert %Hint{kind: :tilt, text: text} = Core.top_hint(report)
      assert text =~ "Nach 2+ Niederlagen in Folge gewinnst du nur 20,0 % (10 Spiele"
    end

    test "strongest champion and worst matchup" do
      report = %Report{
        games: 100,
        win_rate: 50.0,
        champion_pool: [row("Ahri", 30, 21, "Ahri")],
        matchups: [row({"Ahri", "Zed"}, 6, 3, "Ahri vs. Zed")]
      }

      assert %Hint{kind: :champion, text: "Mit Ahri gewinnst du 70,0 % (30 Spiele)" <> _} =
               Core.top_hint(report)

      report = %{report | matchups: [row({"Ahri", "Zed"}, 6, 1, "Ahri vs. Zed")]}
      assert %Hint{kind: :matchup, text: "Ahri vs. Zed: nur 16,7 %" <> _} = Core.top_hint(report)
    end

    test "nil when nothing stands out" do
      report = %Report{games: 100, win_rate: 50.0, champion_pool: [row("Ahri", 30, 16)]}
      assert Core.top_hint(report) == nil
    end
  end

  describe "top_champions/2 and put_meta/2" do
    test "top Mid/Top champions by games with main role" do
      games =
        List.duplicate(game(champion_name: "Ahri", win: true), 3) ++
          [game(champion_name: "Ahri", win: false, team_position: "TOP")] ++
          List.duplicate(game(champion_name: "Garen", team_position: "TOP", win: false), 2) ++
          List.duplicate(game(champion_name: "Jinx", team_position: "BOTTOM"), 9) ++
          [game(champion_name: "Zed", remake: true)] ++
          for(c <- ~w(A B C D), do: game(champion_name: c))

      rows = Core.top_champions(games)

      assert [
               %ChampionRow{champion: "Ahri", role: "MIDDLE", games: 4, wins: 3, win_rate: 75.0},
               %ChampionRow{champion: "Garen", role: "TOP", games: 2, win_rate: +0.0}
               | rest
             ] = rows

      assert Enum.map(rest, & &1.champion) == ~w(A B C)
    end

    test "meta values and strength" do
      source = %Source{patches: ["16.24"], tiers: ["GOLD"], games: 500, min_games: 20}

      strong = %ChampionView{
        champion: "Ahri",
        role: "MIDDLE",
        source: source,
        win_rate: 53.0,
        strength: :strong
      }

      thin = %ChampionView{
        champion: "Garen",
        role: "TOP",
        source: %{source | games: 3, low_sample?: true},
        strength: :weak
      }

      rows = [
        %ChampionRow{champion: "Ahri", role: "MIDDLE"},
        %ChampionRow{champion: "Garen", role: "TOP"},
        %ChampionRow{champion: "Zed", role: "MIDDLE"}
      ]

      assert [ahri, garen, zed] =
               Core.put_meta(rows, %{"Ahri" => strong, "Garen" => thin, "Zed" => nil})

      assert ahri.strength == :strong and ahri.meta == strong
      assert garen.strength == nil and garen.meta == thin
      assert zed.meta == nil and zed.strength == nil
      assert Core.strength_label(:strong) == "stark im Patch"
      assert Core.strength_label(:average) == "durchschnittlich"
      assert Core.strength_label(:weak) == "schwach im Patch"
    end
  end

  describe "live/4" do
    defp player(attrs), do: struct!(%Player{team: :chaos}, attrs)

    defp snapshot(attrs \\ []) do
      me = player(team: :order, riot_id: "Me#EUW", champion_id: "Ahri", position: "MIDDLE")

      struct!(
        %Snapshot{
          active_riot_id: "Me#EUW",
          me: me,
          game_time: 600.0,
          level: 7,
          enemies: [
            player(champion_id: "Zed", champion_name: "Zed", position: "MIDDLE"),
            player(champion_id: "Garen", champion_name: "Garen", position: "TOP")
          ]
        },
        attrs
      )
    end

    test "in game with the lane opponent by role" do
      assert %Live{
               state: :in_game,
               champion: "Ahri",
               champion_name: "Ahri",
               opponent: "Zed",
               opponent_basis: :position,
               game_time: 600.0,
               level: 7
             } = Core.live({:ok, snapshot()}, "me#euw", [], %{"Ahri" => "Ahri"})
    end

    test "lane opponent from the history when roles are missing" do
      snap = snapshot(enemies: Enum.map(snapshot().enemies, &%{&1 | position: ""}))
      games = [game(opponent_champion_name: "Garen"), game(opponent_champion_name: "Garen")]

      assert %Live{opponent: "Garen", opponent_basis: :history} =
               Core.live({:ok, snap}, "Me#EUW", games)

      assert %Live{state: :in_game, opponent: nil} = Core.live({:ok, snap}, "Me#EUW", [])
    end

    test "playing?/2" do
      assert Core.playing?({:ok, snapshot()}, "Me#EUW")
      refute Core.playing?({:ok, snapshot()}, "Other#EUW")
      refute Core.playing?({:ok, snapshot(me: nil)}, "Me#EUW")
      refute Core.playing?({:error, :not_in_game}, "Me#EUW")
    end

    test "someone else, not in game and errors" do
      assert %Live{state: :other_player, other_riot_id: "Me#EUW"} =
               Core.live({:ok, snapshot()}, "Other#EUW", [])

      assert %Live{state: :not_in_game} = Core.live({:error, :not_in_game}, "Me#EUW", [])
      assert %Live{state: :not_in_game} = Core.live({:error, {:http_error, 500}}, "Me#EUW", [])
      assert %Live{state: :not_in_game} = Core.live({:ok, snapshot(me: nil)}, "Me#EUW", [])
    end
  end

  describe "api_key_state/3" do
    test "missing, invalid and ok" do
      assert Core.api_key_state(false, nil, nil) == :missing
      assert Core.api_key_state(true, nil, nil) == :ok
      assert Core.api_key_state(true, %CrawlStatus{state: :running}, nil) == :ok

      crawl = %CrawlStatus{
        state: :error,
        last_error: "Riot-API: API-Key ungültig oder abgelaufen"
      }

      assert Core.api_key_state(true, crawl, nil) == :invalid

      other = %CrawlStatus{state: :error, last_error: "Riot-API: HTTP 500"}
      assert Core.api_key_state(true, other, nil) == :ok

      sync = %SyncStatus{puuid: "p", state: :error, error: :forbidden}
      assert Core.api_key_state(true, other, sync) == :invalid
      assert Core.api_key_state(true, nil, %{sync | error: :rate_limited}) == :ok
    end
  end

  test "ago/2" do
    now = ~U[2026-12-19 12:00:00Z]
    assert Core.ago(nil, now) == "noch nie"
    assert Core.ago(~U[2026-12-19 11:59:30Z], now) == "gerade eben"
    assert Core.ago(~U[2026-12-19 11:55:00Z], now) == "vor 5 Min."
    assert Core.ago(~U[2026-12-19 09:00:00Z], now) == "vor 3 Std."
    assert Core.ago(~U[2026-12-18 09:00:00Z], now) == "vor 1 Tag"
    assert Core.ago(~U[2026-12-10 12:00:00Z], now) == "vor 9 Tagen"
  end
end
