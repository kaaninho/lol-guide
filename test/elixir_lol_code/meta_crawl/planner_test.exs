defmodule ElixirLolCode.MetaCrawl.PlannerTest do
  # Globale Memory-Adapter und App-Env → nicht async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import ElixirLolCode.InsightsFactory, only: [game: 1]

  alias ElixirLolCode.Adapters.{CrawlStoreMemory, MatchStoreMemory, MetaStoreMemory}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Meta.Increment
  alias ElixirLolCode.MetaCrawl.{MatchJob, Planner, Player}

  @now ~U[2026-12-19 12:00:00Z]

  setup do
    CrawlStoreMemory.reset()
    MetaStoreMemory.reset()
    MatchStoreMemory.reset()

    old = Application.get_env(:elixir_lol_code, :meta_crawl)
    on_exit(fn -> Application.put_env(:elixir_lol_code, :meta_crawl, old) end)
    :ok
  end

  defp put_tiers(tiers),
    do:
      Application.put_env(
        :elixir_lol_code,
        :meta_crawl,
        Keyword.put(Application.get_env(:elixir_lol_code, :meta_crawl), :tiers, tiers)
      )

  defp player(puuid, attrs \\ []),
    do: struct!(%Player{puuid: puuid, platform: "euw1", tier: "GOLD", division: "III"}, attrs)

  defp put_players(players) do
    CrawlStoreMemory.upsert_players(players)
    Enum.each(players, &CrawlStoreMemory.update_player/1)
  end

  defp crawled?(puuid), do: CrawlStoreMemory.get_player(puuid).last_crawled_at == @now

  defp queued_ids,
    do: 100 |> CrawlStoreMemory.next_matches() |> Enum.map(& &1.match_id) |> Enum.sort()

  describe "plan/1" do
    test "without players: one ladder page, then the new players' recent solo games" do
      assert {:ok, 8} = Planner.plan(@now)

      # Rangliste Silber IV Seite 1: zwei gültige Einträge (inaktiv/ohne puuid fallen weg)
      assert %{players: 2} = CrawlStoreMemory.counts()

      assert CrawlStoreMemory.get_state("ladder") == %{
               "next" => 1,
               "pages" => %{"SILVER IV" => 2}
             }

      assert %Player{tier: "SILVER", division: "IV", last_crawled_at: @now} =
               p1 = CrawlStoreMemory.get_player("PUUID-LADDER-1")

      assert p1.next_crawl_at == DateTime.add(@now, 3, :day)
      assert crawled?("PUUID-LADDER-2")

      # LADDER-1: 6 Spiele, LADDER-2: die zwei Solo/Duo-Spiele aus match_ids.json (Flex fällt weg)
      assert queued_ids() ==
               Enum.sort(
                 for(n <- 1..6, do: "EUW1_710000000#{n}") ++
                   ["EUW1_7000000001", "EUW1_7000000002"]
               )

      assert [%MatchJob{tier: "SILVER", region: "europe", priority: 50} | _] =
               CrawlStoreMemory.next_matches(100)

      assert CrawlStoreMemory.get_state("mix") == %{"targeted" => 0, "broad" => 8}

      # alle frisch abgefragt → nächste Runde holt die nächste Division
      assert {:ok, 0} = Planner.plan(@now)
      assert CrawlStoreMemory.get_state("ladder")["next"] == 2
    end

    test "already counted matches are not queued again" do
      MetaStoreMemory.ingest(%Increment{
        match_id: "EUW1_7000000002",
        patch: "16.24",
        tier: "GOLD"
      })

      put_players(for i <- 1..5, do: player("P#{i}"))

      assert {:ok, 1} = Planner.plan(@now)
      assert queued_ids() == ["EUW1_7000000001"]
    end

    test "enough broad players due: no ladder request, at most 4 players" do
      put_players(for i <- 1..6, do: player("P#{i}"))

      assert {:ok, _} = Planner.plan(@now)
      assert CrawlStoreMemory.get_state("ladder") == nil
      assert Enum.count(1..6, &crawled?("P#{&1}")) == 4
    end

    test "many targeted players do not crowd out the broad ones" do
      put_players(
        for(i <- 1..250, do: player("T#{i}", priority: 70)) ++
          for(i <- 1..6, do: player("B#{i}", priority: 50))
      )

      # Gezielte liegen weit vorn → die breite Klasse ist dran.
      CrawlStoreMemory.put_state("mix", %{"targeted" => 100, "broad" => 0})

      assert {:ok, _} = Planner.plan(@now)
      assert Enum.any?(1..6, &crawled?("B#{&1}"))
      assert CrawlStoreMemory.get_state("ladder") == nil
    end

    test "with a ladder request only 4 more requests (5 in total)" do
      put_players([
        player("T1", priority: 90) | for(i <- 1..6, do: player("T#{i + 1}", priority: 80))
      ])

      assert {:ok, _} = Planner.plan(@now)
      assert CrawlStoreMemory.get_state("ladder")["next"] == 1

      crawled =
        Enum.filter(
          CrawlStoreMemory.due_players(DateTime.add(@now, 30, :day), 100),
          &(&1.last_crawled_at == @now)
        )

      assert length(crawled) == 4
    end

    test "the quota picks the class that lags behind" do
      CrawlStoreMemory.put_state("mix", %{"targeted" => 100, "broad" => 0})
      put_players([player("T", priority: 90) | for(i <- 1..5, do: player("B#{i}"))])

      assert {:ok, _} = Planner.plan(@now)
      refute crawled?("T")
      assert Enum.count(1..5, &crawled?("B#{&1}")) == 4

      %{"targeted" => targeted, "broad" => broad} = CrawlStoreMemory.get_state("mix")
      assert targeted == 100 and broad == 2
    end

    test "targeted players come first when the quota allows and are due again after a day" do
      put_players([player("T", priority: 90) | for(i <- 1..5, do: player("B#{i}"))])

      assert {:ok, _} = Planner.plan(@now)
      assert %Player{next_crawl_at: next} = CrawlStoreMemory.get_player("T")
      assert next == DateTime.add(@now, 1, :day)
    end

    test "a failing player is logged, retried later, the others go on" do
      put_players([
        player("PUUID-IDS-BROKEN", priority: 100) | for(i <- 1..5, do: player("B#{i}"))
      ])

      log =
        capture_log(fn -> assert {:ok, 2} = Planner.plan(@now) end)

      assert log =~ "PUUID-IDS-BROKEN"
      broken = CrawlStoreMemory.get_player("PUUID-IDS-BROKEN")
      assert broken.last_crawled_at == nil
      assert broken.next_crawl_at == DateTime.add(@now, 6, :hour)
      assert Enum.count(1..5, &crawled?("B#{&1}")) == 3
    end

    test "rate limited while fetching match ids: stop at once" do
      put_players([
        player("PUUID-MASTERY-BROKEN", priority: 100) | for(i <- 1..5, do: player("B#{i}"))
      ])

      assert {:error, :rate_limited} = Planner.plan(@now)
      assert CrawlStoreMemory.get_player("PUUID-MASTERY-BROKEN").next_crawl_at == nil
      refute Enum.any?(1..5, &crawled?("B#{&1}"))
      assert queued_ids() == []
    end

    test "rate limited on the ladder: stop at once" do
      put_tiers(["LIMITED"])
      assert {:error, :rate_limited} = Planner.plan(@now)
      assert CrawlStoreMemory.get_state("ladder") == nil
    end

    test "a failing ladder division is skipped, known players are still crawled" do
      put_tiers(["BROKEN"])
      put_players([player("B1")])

      log = capture_log(fn -> assert {:ok, 2} = Planner.plan(@now) end)
      assert log =~ "Rangliste BROKEN IV"
      assert CrawlStoreMemory.get_state("ladder") == %{"next" => 1, "pages" => %{}}
      assert crawled?("B1")
    end
  end

  describe "feedback/3" do
    defp job(source),
      do: %MatchJob{match_id: "M1", region: "europe", tier: "GOLD", source_puuid: source}

    defp participants(role, champion) do
      [
        %{puuid: "OTHER", role: "MIDDLE", champion: "Zed"},
        %{puuid: "SRC", role: role, champion: champion}
      ]
    end

    test "Mid/Top raises the priority and brings the next fetch forward" do
      last = DateTime.add(@now, -1, :hour)

      put_players([
        player("SRC", last_crawled_at: last, next_crawl_at: DateTime.add(last, 3, :day))
      ])

      assert :ok = Planner.feedback(job("SRC"), participants("MIDDLE", "Ahri"), @now)

      assert %Player{priority: 60, main_role: "MIDDLE", next_crawl_at: next} =
               CrawlStoreMemory.get_player("SRC")

      assert next == DateTime.add(last, 1, :day)
    end

    test "the user's champion pool counts, other games lower the priority" do
      MatchStoreMemory.upsert_tracked_player(%TrackedPlayer{puuid: "me", platform: "euw1"})

      MatchStoreMemory.put_games([
        game(puuid: "me", champion_name: "Yasuo", opponent_champion_name: "Zed")
      ])

      put_players([player("SRC")])
      assert :ok = Planner.feedback(job("SRC"), participants("BOTTOM", "Zed"), @now)
      assert %Player{priority: 60, main_role: "BOTTOM"} = CrawlStoreMemory.get_player("SRC")

      assert %{"champions" => ["Yasuo", "Zed"], "computed_at" => _} =
               CrawlStoreMemory.get_state("pool")

      assert :ok = Planner.feedback(job("SRC"), participants("UTILITY", "Lulu"), @now)
      assert %Player{priority: 50, main_role: "UTILITY"} = CrawlStoreMemory.get_player("SRC")
    end

    test "unknown Mid/Top players of the lobby are added as targeted and due at once" do
      put_players([player("SRC"), player("KNOWN", tier: "SILVER", division: "I")])

      participants = [
        %{puuid: "SRC", role: "BOTTOM", champion: "Jinx"},
        %{puuid: "NEWMID", role: "MIDDLE", champion: "Zed"},
        %{puuid: "KNOWN", role: "TOP", champion: "Garen"},
        %{puuid: "NEWSUP", role: "UTILITY", champion: "Lulu"}
      ]

      assert :ok = Planner.feedback(job("SRC"), participants, @now)

      assert %Player{tier: "GOLD", division: "III", main_role: "MIDDLE", priority: 60} =
               CrawlStoreMemory.get_player("NEWMID")

      assert %Player{tier: "SILVER", division: "I", priority: 50} =
               CrawlStoreMemory.get_player("KNOWN")

      assert CrawlStoreMemory.get_player("NEWSUP") == nil
      assert "NEWMID" in Enum.map(CrawlStoreMemory.due_players(@now, 10), & &1.puuid)
    end

    test "the pool is cached for an hour" do
      CrawlStoreMemory.put_state("pool", %{
        "computed_at" => DateTime.to_unix(@now) - 60,
        "champions" => ["Lulu"]
      })

      put_players([player("SRC")])
      assert :ok = Planner.feedback(job("SRC"), participants("UTILITY", "Lulu"), @now)
      assert CrawlStoreMemory.get_player("SRC").priority == 60

      later = DateTime.add(@now, 2, :hour)
      assert :ok = Planner.feedback(job("SRC"), participants("UTILITY", "Lulu"), later)
      assert CrawlStoreMemory.get_player("SRC").priority == 50
      assert CrawlStoreMemory.get_state("pool")["champions"] == []
    end

    test "unknown source players are not added, missing participants change nothing" do
      assert :ok = Planner.feedback(job("SRC"), participants("MIDDLE", "Ahri"), @now)
      assert CrawlStoreMemory.get_player("SRC") == nil
      assert :ok = Planner.feedback(job(nil), [], @now)

      put_players([player("SRC")])
      assert :ok = Planner.feedback(job("SRC"), [], @now)
      assert CrawlStoreMemory.get_player("SRC").priority == 50
    end
  end
end
