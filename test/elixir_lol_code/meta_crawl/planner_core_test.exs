defmodule ElixirLolCode.MetaCrawl.PlannerCoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory, only: [game: 1]

  alias ElixirLolCode.MetaCrawl.{MatchJob, Player}
  alias ElixirLolCode.MetaCrawl.Planner.Core

  @now ~U[2026-12-19 12:00:00Z]
  @tiers ~w(SILVER GOLD)

  defp player(attrs \\ []),
    do: struct!(%Player{puuid: "P", platform: "euw1", tier: "SILVER", division: "II"}, attrs)

  describe "ladder cursor" do
    test "slots run Silver IV..I, then Gold IV..I" do
      assert Core.ladder_slots(@tiers) == [
               {"SILVER", "IV"},
               {"SILVER", "III"},
               {"SILVER", "II"},
               {"SILVER", "I"},
               {"GOLD", "IV"},
               {"GOLD", "III"},
               {"GOLD", "II"},
               {"GOLD", "I"}
             ]
    end

    test "starts at Silver IV page 1 and visits each division in turn" do
      assert Core.next_ladder_request(nil, @tiers) == {"SILVER", "IV", 1}

      {requests, _cursor} =
        Enum.map_reduce(1..10, nil, fn _, cursor ->
          request = Core.next_ladder_request(cursor, @tiers)
          {request, Core.advance_ladder(cursor, @tiers, request, 205)}
        end)

      assert Enum.take(requests, 9) |> Enum.map(fn {t, d, _} -> {t, d} end) ==
               Core.ladder_slots(@tiers) ++ [{"SILVER", "IV"}]

      assert Enum.at(requests, 7) == {"GOLD", "I", 1}
      assert Enum.at(requests, 8) == {"SILVER", "IV", 2}
      assert Enum.at(requests, 9) == {"SILVER", "III", 2}
    end

    test "an empty page sends the division back to page 1" do
      cursor = %{"next" => 2, "pages" => %{"SILVER II" => 7}}
      assert Core.next_ladder_request(cursor, @tiers) == {"SILVER", "II", 7}

      cursor = Core.advance_ladder(cursor, @tiers, {"SILVER", "II", 7}, 0)
      assert cursor == %{"next" => 3, "pages" => %{"SILVER II" => 1}}
    end

    test "after an error the next division is asked, the page stays" do
      cursor = %{"next" => 7, "pages" => %{"GOLD I" => 4}}
      assert Core.skip_ladder(cursor, @tiers) == %{"next" => 0, "pages" => %{"GOLD I" => 4}}
      assert Core.skip_ladder(nil, @tiers) == %{"next" => 1, "pages" => %{}}
    end

    test "survives a broken or outdated cursor and no tiers" do
      assert Core.next_ladder_request(%{"next" => 99}, @tiers) == {"SILVER", "IV", 1}

      assert Core.next_ladder_request(%{"next" => "x", "pages" => %{}}, ["GOLD"]) ==
               {"GOLD", "IV", 1}

      assert Core.next_ladder_request(nil, []) == nil

      assert %{"next" => 0} =
               Core.advance_ladder(%{"next" => 3}, ["GOLD"], {"GOLD", "I", 1}, 10)
    end
  end

  describe "ladder_players/2" do
    test "maps entries, drops inactive ones and entries without puuid" do
      entries = [
        %{"puuid" => "A", "tier" => "SILVER", "rank" => "IV", "queueType" => "RANKED_SOLO_5x5"},
        %{"puuid" => "B", "tier" => "GOLD", "rank" => "I", "inactive" => true},
        %{"summonerId" => "no-puuid", "tier" => "GOLD", "rank" => "I"},
        %{"puuid" => "", "tier" => "GOLD", "rank" => "I"},
        %{"puuid" => "C", "tier" => "GOLD", "rank" => "I", "queueType" => "RANKED_FLEX_SR"},
        %{"puuid" => "D", "tier" => "GOLD"}
      ]

      assert [
               %Player{
                 puuid: "A",
                 platform: "euw1",
                 tier: "SILVER",
                 division: "IV",
                 priority: 50
               },
               %Player{puuid: "D", tier: "GOLD", division: nil, main_role: nil}
             ] = Core.ladder_players(entries, "euw1")
    end
  end

  describe "champion_pool/2" do
    test "top own Mid/Top champions plus their most frequent lane opponents" do
      games =
        List.duplicate(game(champion_name: "Yasuo", opponent_champion_name: "Zed"), 3) ++
          List.duplicate(game(champion_name: "Ahri", opponent_champion_name: "Zed"), 2) ++
          [
            game(champion_name: "Ahri", opponent_champion_name: "Syndra"),
            game(champion_name: "Garen", team_position: "TOP", opponent_champion_name: "Darius"),
            game(
              champion_name: "Thresh",
              team_position: "UTILITY",
              opponent_champion_name: "Lulu"
            ),
            game(champion_name: "Teemo", remake: true, opponent_champion_name: "Nasus"),
            game(champion_name: "Yasuo", opponent_champion_name: nil)
          ]

      assert Core.champion_pool(games) == ~w(Ahri Darius Garen Syndra Yasuo Zed)

      # Limits: only Yasuo (4) as own champion, only its most frequent opponent
      assert Core.champion_pool(games, own: 1, opponents: 1) == ~w(Yasuo Zed)
      assert Core.champion_pool([]) == []
    end

    test "pool cache is fresh for max_age seconds" do
      state = Core.pool_state(["Ahri"], @now)
      assert state == %{"computed_at" => DateTime.to_unix(@now), "champions" => ["Ahri"]}
      assert Core.pool_fresh?(state, DateTime.add(@now, 3599), 3600)
      refute Core.pool_fresh?(state, DateTime.add(@now, 3600), 3600)
      refute Core.pool_fresh?(nil, @now, 3600)
      refute Core.pool_fresh?(%{"champions" => []}, @now, 3600)
    end
  end

  describe "classes and choice" do
    test "class follows the learned priority" do
      assert Core.class(player(priority: 50)) == :broad
      assert Core.class(player(priority: 60)) == :targeted
    end

    test "wanted_class picks the class that lags behind pool_share" do
      assert Core.wanted_class(nil, 0.5) == :targeted
      assert Core.wanted_class(%{"targeted" => 10, "broad" => 10}, 0.5) == :targeted
      assert Core.wanted_class(%{"targeted" => 11, "broad" => 10}, 0.5) == :broad
      assert Core.wanted_class(%{"targeted" => 30, "broad" => 70}, 0.3) == :targeted
      assert Core.wanted_class(%{"targeted" => 31, "broad" => 69}, 0.3) == :broad
    end

    test "pick_player takes the first due player of the wanted class, else the first one" do
      broad = player(puuid: "B", priority: 50)
      targeted = player(puuid: "T", priority: 80)

      assert {%Player{puuid: "T"}, :targeted} = Core.pick_player([targeted, broad], nil, 0.5)

      assert {%Player{puuid: "B"}, :broad} =
               Core.pick_player([targeted, broad], %{"targeted" => 5, "broad" => 0}, 0.5)

      assert {%Player{puuid: "B"}, :broad} = Core.pick_player([broad], nil, 0.5)
      assert Core.pick_player([], nil, 0.5) == nil
    end

    test "record_mix counts and damps the totals" do
      assert Core.record_mix(nil, :targeted, 4) == %{"targeted" => 4, "broad" => 0}

      assert Core.record_mix(%{"targeted" => 4, "broad" => 0}, :broad, 6) == %{
               "targeted" => 4,
               "broad" => 6
             }

      damped = Core.record_mix(%{"targeted" => 300, "broad" => 100}, :broad, 100)
      assert_in_delta damped["targeted"] + damped["broad"], 400, 0.001
      assert_in_delta damped["targeted"] / 400, 0.6, 0.001
    end

    test "need_ladder? when too few broad players are due" do
      assert Core.need_ladder?([], 1)
      assert Core.need_ladder?([player(priority: 90), player(priority: 50)], 2)
      refute Core.need_ladder?([player(priority: 50), player(priority: 10)], 2)
    end
  end

  describe "match lists" do
    test "start_time lies days before now" do
      assert Core.start_time(@now, 14) == DateTime.to_unix(@now) - 14 * 86_400
    end

    test "jobs skip counted and duplicate ids, keep the order and share one priority" do
      p = player(puuid: "SRC", tier: "GOLD")

      assert [
               %MatchJob{
                 match_id: "M1",
                 region: "europe",
                 tier: "GOLD",
                 source_puuid: "SRC",
                 priority: 50
               },
               %MatchJob{match_id: "M3", priority: 50}
             ] = Core.jobs(["M1", "M2", "M3", "M1"], MapSet.new(["M2"]), p, "europe")
    end

    test "crawled sets the next fetch by class, errors retry later" do
      targeted = Core.crawled(player(priority: 70), :ok, @now)
      assert targeted.last_crawled_at == @now
      assert targeted.next_crawl_at == DateTime.add(@now, 1, :day)

      broad = Core.crawled(player(priority: 50), :ok, @now)
      assert broad.next_crawl_at == DateTime.add(@now, 3, :day)

      failed = Core.crawled(player(priority: 50, last_crawled_at: nil), :error, @now)
      assert failed.last_crawled_at == nil
      assert failed.next_crawl_at == DateTime.add(@now, 6, :hour)
    end
  end

  describe "learn/3" do
    test "Mid/Top and pool champions raise the priority, other games lower it" do
      pool = ["Yasuo"]

      assert %Player{priority: 60, main_role: "MIDDLE"} =
               Core.learn(player(), %{role: "MIDDLE", champion: "Ahri"}, pool)

      assert %Player{priority: 70, main_role: "TOP"} =
               Core.learn(player(), %{role: "TOP", champion: "Yasuo"}, pool)

      assert %Player{priority: 60, main_role: "BOTTOM"} =
               Core.learn(player(), %{role: "BOTTOM", champion: "Yasuo"}, pool)

      assert %Player{priority: 40, main_role: "UTILITY"} =
               Core.learn(player(), %{role: "UTILITY", champion: "Lulu"}, pool)

      assert %Player{priority: 40, main_role: "JUNGLE"} =
               Core.learn(player(main_role: "JUNGLE"), %{role: nil, champion: "Lulu"}, pool)
    end

    test "priority stays within 0..100" do
      assert Core.learn(player(priority: 95), %{role: "MIDDLE", champion: "Yasuo"}, ["Yasuo"]).priority ==
               100

      assert Core.learn(player(priority: 5), %{role: "UTILITY", champion: "Lulu"}, []).priority ==
               0
    end

    test "a class change moves next_crawl_at to the new interval" do
      crawled = Core.crawled(player(priority: 50), :ok, @now)
      assert crawled.next_crawl_at == DateTime.add(@now, 3, :day)

      learned = Core.learn(crawled, %{role: "MIDDLE", champion: "Ahri"}, [])
      assert learned.next_crawl_at == DateTime.add(@now, 1, :day)

      # same class → unchanged
      again = Core.learn(learned, %{role: "MIDDLE", champion: "Ahri"}, [])
      assert again.next_crawl_at == learned.next_crawl_at

      # never crawled → nothing to move
      assert Core.learn(player(), %{role: "MIDDLE", champion: "Ahri"}, []).next_crawl_at == nil
    end
  end

  describe "lobby_players/5" do
    test "Mid/Top teammates and opponents become targeted players of the job's tier" do
      job = %MatchJob{match_id: "M1", region: "europe", tier: "SILVER", source_puuid: "SRC"}
      source = %Player{puuid: "SRC", platform: "euw1", tier: "SILVER", division: "II"}

      participants = [
        %{puuid: "SRC", role: "MIDDLE", champion: "Ahri"},
        %{puuid: "MID2", role: "MIDDLE", champion: "Yasuo"},
        %{puuid: "TOP1", role: "TOP", champion: "Garen"},
        %{puuid: "TOP1", role: "TOP", champion: "Garen"},
        %{puuid: "SUP", role: "UTILITY", champion: "Yasuo"},
        %{puuid: "NOROLE", role: nil, champion: "Yasuo"},
        %{puuid: "", role: "TOP", champion: "Darius"}
      ]

      assert [
               %Player{
                 puuid: "MID2",
                 platform: "euw1",
                 tier: "SILVER",
                 division: "II",
                 main_role: "MIDDLE",
                 priority: 70,
                 next_crawl_at: nil
               },
               %Player{puuid: "TOP1", main_role: "TOP", priority: 60}
             ] = Core.lobby_players(job, source, participants, ["Yasuo"], "euw1")
    end

    test "without source player the division stays unknown, without tier nobody is added" do
      job = %MatchJob{match_id: "M1", region: "europe", tier: "GOLD", source_puuid: "SRC"}
      mid = [%{puuid: "MID2", role: "MIDDLE", champion: "Zed"}]

      assert [%Player{tier: "GOLD", division: nil}] =
               Core.lobby_players(job, nil, mid, [], "euw1")

      assert Core.lobby_players(%{job | tier: nil}, nil, mid, [], "euw1") == []
    end
  end

  describe "simulation: share of targeted games over processed games" do
    # Spielt Planer und Runner nach: Spieler sind gezielt oder breit, jeder Abruf liefert
    # 0..20 neue Spiele, der Runner arbeitet die Warteschlange strikt nach Priorität und
    # Einreihungsreihenfolge ab (wie `CrawlStore.next_matches/1`) und plant neu, wenn
    # wenig drin ist.
    defp simulate(targeted_share_of_players, players_count, processed_target, seed) do
      :rand.seed(:exsss, seed)

      players =
        for i <- 1..players_count do
          priority = if :rand.uniform() < targeted_share_of_players, do: 80, else: 50
          player(puuid: "P#{i}", priority: priority)
        end
        |> Enum.sort_by(&(-&1.priority))

      loop(%{due: players, queue: [], mix: nil, seq: 0, processed: []}, processed_target)
    end

    defp loop(%{processed: processed}, target) when length(processed) >= target,
      do: Enum.take(Enum.reverse(processed), target)

    defp loop(state, target) do
      state = if length(state.queue) < 10, do: plan_round(state), else: state

      case state.queue do
        [] ->
          Enum.reverse(state.processed)

        _ ->
          {batch, rest} =
            state.queue
            |> Enum.sort_by(fn {seq, job, _} -> {-job.priority, seq} end)
            |> Enum.split(3)

          loop(
            %{state | queue: rest, processed: Enum.map(batch, &elem(&1, 2)) ++ state.processed},
            target
          )
      end
    end

    defp plan_round(state) do
      Enum.reduce(1..4, state, fn _, state ->
        case Core.pick_player(state.due, state.mix, 0.5) do
          nil ->
            state

          {picked, class} ->
            ids = for n <- 1..Enum.random(0..20)//1, do: "#{picked.puuid}-#{n}"
            jobs = Core.jobs(ids, MapSet.new(), picked, "europe")

            {queued, seq} =
              Enum.map_reduce(jobs, state.seq, fn job, seq -> {{seq + 1, job, class}, seq + 1} end)

            %{
              state
              | due: List.delete(state.due, picked),
                queue: state.queue ++ queued,
                seq: seq,
                mix: Core.record_mix(state.mix, class, length(jobs))
            }
        end
      end)
    end

    defp share(processed), do: Enum.count(processed, &(&1 == :targeted)) / length(processed)

    test "about half of the processed games are targeted, whatever the player mix" do
      for {players_share, seed} <- [{0.2, {1, 2, 3}}, {0.4, {4, 5, 6}}, {0.8, {7, 8, 9}}] do
        processed = simulate(players_share, 2_000, 5_000, seed)
        assert length(processed) == 5_000
        assert_in_delta share(processed), 0.5, 0.03, "player share #{players_share}"

        # ... und zwar auch in jedem Abschnitt, nicht nur im Mittel (kein Verhungern)
        for chunk <- Enum.chunk_every(processed, 1_000) do
          assert_in_delta share(chunk), 0.5, 0.08
        end
      end
    end

    test "with too few targeted players the broad games keep flowing" do
      processed = simulate(0.02, 300, 2_000, {1, 1, 1})
      assert length(processed) == 2_000
      assert share(processed) < 0.2
      assert Enum.count(processed, &(&1 == :broad)) > 1_600
    end
  end
end
