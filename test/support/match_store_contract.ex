defmodule ElixirLolCode.MatchStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.MatchStore`-Adapter.

      use ElixirLolCode.MatchStoreContract, store: ElixirLolCode.Adapters.MatchStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig
  (Ecto-Sandbox bzw. `MatchStoreMemory.reset/0` im `setup`).
  """

  alias ElixirLolCode.Matches.Core

  @fixtures Path.expand("fixtures/riot", __DIR__)

  @doc "Roh-Match, Roh-Timeline (oder nil) und PlayerGames der Fixture `n`."
  def fixture_match(n) do
    raw_match = read_fixture("match_EUW1_700000000#{n}.json")
    timeline_path = Path.join(@fixtures, "timeline_EUW1_700000000#{n}.json")
    raw_timeline = if File.exists?(timeline_path), do: read_fixture(Path.basename(timeline_path))
    {:ok, games} = Core.to_player_games(raw_match, raw_timeline, "euw1")
    {raw_match["metadata"]["matchId"], raw_match, raw_timeline, games}
  end

  @doc "Synthetisches 5v5-Match (für allies/enemies mit 10 Teilnehmern)."
  def full_match(match_id, end_ms) do
    participants =
      for {pos, i} <- Enum.with_index(~w(TOP JUNGLE MIDDLE BOTTOM UTILITY)), team <- [100, 200] do
        puuid =
          if {team, pos} == {100, "MIDDLE"}, do: "PUUID-ME", else: "#{match_id}-#{team}-#{pos}"

        %{
          "puuid" => puuid,
          "participantId" => i * 2 + div(team, 200) + 1,
          "riotIdGameName" => "N-" <> puuid,
          "championName" => "C#{i}-#{team}",
          "teamId" => team,
          "teamPosition" => pos,
          "win" => team == 100,
          "kills" => i,
          "deaths" => 1,
          "assists" => 2,
          "totalDamageDealtToChampions" => 1000 * (i + 1)
        }
      end

    raw = %{
      "metadata" => %{"matchId" => match_id},
      "info" => %{
        "gameCreation" => end_ms - 1_800_000,
        "gameDuration" => 1800,
        "gameEndTimestamp" => end_ms,
        "gameVersion" => "16.23.1",
        "queueId" => 420,
        "participants" => participants
      }
    }

    {:ok, games} = Core.to_player_games(raw, nil, "euw1")
    {match_id, raw, nil, games}
  end

  defp read_fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      alias ElixirLolCode.Matches.{PlayerGame, TrackedPlayer}
      import ElixirLolCode.MatchStoreContract, only: [fixture_match: 1, full_match: 2]

      @store unquote(store)
      @me "PUUID-ME"
      @other "PUUID-OTHER"

      defp store!({match_id, raw_match, raw_timeline, games}) do
        assert :ok = @store.store_match(match_id, raw_match, raw_timeline, games)
        games
      end

      defp games_of(games, puuid), do: Enum.filter(games, &(&1.puuid == puuid))

      describe "contract: matches" do
        test "stored_match_ids/1 returns only stored ids" do
          assert @store.stored_match_ids([]) == MapSet.new()
          store!(fixture_match(1))

          assert @store.stored_match_ids(["EUW1_7000000001", "EUW1_X"]) ==
                   MapSet.new(["EUW1_7000000001"])
        end

        test "player_games/2 round-trips the core's PlayerGames exactly" do
          games = store!(fixture_match(1))

          assert @store.player_games(@me) == games_of(games, @me)
          assert @store.player_games(@other) == games_of(games, @other)
        end

        test "allies and enemies are rebuilt for a full 5v5 match" do
          games = store!(full_match("EUW1_FULL", 1_765_000_000_000))
          [expected] = games_of(games, @me)

          assert [stored] = @store.player_games(@me)
          assert stored == expected
          assert length(stored.allies) == 4
          assert length(stored.enemies) == 5

          enemy = "EUW1_FULL-200-TOP"
          assert @store.player_games(enemy) == games_of(games, enemy)
        end

        test "store_match/4 is idempotent and never replaces an existing match" do
          {match_id, raw, timeline, games} = fixture_match(1)
          store!({match_id, raw, timeline, games})

          changed = Enum.map(games, &%{&1 | kills: 99})
          assert :ok = @store.store_match(match_id, %{}, nil, changed)

          assert [%PlayerGame{kills: 8}] = @store.player_games(@me)
          assert @store.count_player_games(@me) == 1
        end

        test "default queue 420, ordered by ended_at desc, queue_id option" do
          store!(fixture_match(1))
          store!(fixture_match(2))
          store!(fixture_match(3))

          assert Enum.map(@store.player_games(@me), & &1.match_id) ==
                   ["EUW1_7000000002", "EUW1_7000000001"]

          assert [%PlayerGame{match_id: "EUW1_7000000003", remake: true}] =
                   @store.player_games(@me, queue_id: 440)

          assert @store.count_player_games(@me) == 2
          assert @store.count_player_games(@me, queue_id: 440) == 1
          assert @store.count_player_games(@me, queue_id: 450) == 0
        end

        test "since and limit options" do
          store!(fixture_match(1))
          store!(fixture_match(2))

          # Match 1 endet 1_765_540_000_000, Match 2 1_765_550_000_000.
          since = DateTime.from_unix!(1_765_540_000_000, :millisecond)
          assert length(@store.player_games(@me, since: since)) == 2

          later = DateTime.add(since, 1, :second)

          assert [%PlayerGame{match_id: "EUW1_7000000002"}] =
                   @store.player_games(@me, since: later)

          assert [%PlayerGame{match_id: "EUW1_7000000002"}] = @store.player_games(@me, limit: 1)
          assert @store.count_player_games(@me, since: later) == 1
        end

        test "raw_matches/1 returns stored raw JSON, unknown ids are missing" do
          {id, raw, timeline, games} = fixture_match(1)
          :ok = @store.store_match(id, raw, timeline, games)

          assert @store.raw_matches([id, "EUW1_UNKNOWN"]) == %{id => raw}
          assert @store.raw_matches([]) == %{}
        end

        test "raw_timelines/1 returns stored timelines, skips missing ones" do
          {id1, raw1, timeline1, games1} = fixture_match(1)
          :ok = @store.store_match(id1, raw1, timeline1, games1)
          {id3, raw3, _timeline3, games3} = fixture_match(3)
          :ok = @store.store_match(id3, raw3, nil, games3)

          assert @store.raw_timelines([id1, id3, "EUW1_UNKNOWN"]) == %{id1 => timeline1}
          assert @store.raw_timelines([]) == %{}
        end

        test "participant_damage/1 reads all participants of all stored raw matches" do
          {id, raw, nil, games} = full_match("EUW1_DMG", 1_765_000_000_000)

          raw =
            update_in(raw, ["info", "participants"], fn participants ->
              participants
              |> Enum.with_index()
              |> Enum.map(fn
                # Älteres Roh-JSON ohne Schadensfelder → nil
                {p, 0} ->
                  p

                {p, i} ->
                  Map.merge(p, %{
                    "physicalDamageDealtToChampions" => 1000 * i,
                    "magicDamageDealtToChampions" => 500,
                    "trueDamageDealtToChampions" => i
                  })
              end)
            end)

          :ok = @store.store_match(id, raw, nil, games)
          # PlayerGames ohne Roh-JSON (z. B. ältere Speicherung) liefern nichts
          {id2, _raw2, nil, games2} = full_match("EUW1_NO_RAW", 1_765_100_000_000)
          :ok = @store.store_match(id2, %{}, nil, games2)

          rows = @store.participant_damage([])
          assert length(rows) == 10

          assert %{champion_name: "C0-100", physical: nil, magic: nil, true_damage: nil} in rows
          assert %{champion_name: "C0-200", physical: 1000, magic: 500, true_damage: 1} in rows
          assert %{champion_name: "C4-200", physical: 9000, magic: 500, true_damage: 9} in rows

          assert @store.participant_damage(queue_id: 440) == []
        end

        test "count_matches/1 counts stored matches of all players per queue" do
          assert @store.count_matches([]) == 0
          store!(fixture_match(1))
          store!(full_match("EUW1_FULL", 1_765_000_000_000))

          assert @store.count_matches([]) == 2
          assert @store.count_matches(queue_id: 420) == 2
          assert @store.count_matches(queue_id: 440) == 0
        end

        test "unknown player has no games" do
          store!(fixture_match(1))
          assert @store.player_games("PUUID-NOBODY") == []
          assert @store.count_player_games("PUUID-NOBODY") == 0
        end
      end

      describe "contract: tracked players" do
        test "upsert creates with defaults and get returns it" do
          player = %TrackedPlayer{puuid: "P1", game_name: "A", tag_line: "EUW", platform: "euw1"}

          assert {:ok, ^player} = @store.upsert_tracked_player(player)
          assert @store.get_tracked_player("P1") == player
          assert @store.get_tracked_player("P2") == nil
        end

        test "upsert keeps sync fields of an existing player" do
          synced_at = ~U[2026-12-01 10:00:00.123456Z]

          @store.upsert_tracked_player(%TrackedPlayer{
            puuid: "P1",
            game_name: "A",
            platform: "euw1"
          })

          assert {:ok, _} =
                   @store.update_tracked_player("P1", %{
                     auto_sync: true,
                     backfilled_count: 120,
                     backfill_target: 500,
                     backfill_done: true,
                     last_synced_at: synced_at
                   })

          assert {:ok, merged} =
                   @store.upsert_tracked_player(%TrackedPlayer{
                     puuid: "P1",
                     game_name: "Renamed",
                     tag_line: "NEW",
                     platform: "eun1"
                   })

          expected = %TrackedPlayer{
            puuid: "P1",
            game_name: "Renamed",
            tag_line: "NEW",
            platform: "eun1",
            auto_sync: true,
            backfilled_count: 120,
            backfill_target: 500,
            backfill_done: true,
            last_synced_at: synced_at
          }

          assert merged == expected
          assert @store.get_tracked_player("P1") == expected
        end

        test "update returns the updated player or :not_found" do
          @store.upsert_tracked_player(%TrackedPlayer{puuid: "P1", platform: "euw1"})

          assert {:ok, %TrackedPlayer{auto_sync: true, backfilled_count: 3}} =
                   @store.update_tracked_player("P1", %{auto_sync: true, backfilled_count: 3})

          assert %TrackedPlayer{auto_sync: true, backfilled_count: 3} =
                   @store.get_tracked_player("P1")

          assert @store.update_tracked_player("NOPE", %{auto_sync: true}) == {:error, :not_found}
        end

        test "find_tracked_player/3 matches name and tag case-insensitively per platform" do
          {:ok, _} =
            @store.upsert_tracked_player(%TrackedPlayer{
              puuid: "P-FIND",
              game_name: "Faker Fan",
              tag_line: "EUW",
              platform: "euw1"
            })

          assert %TrackedPlayer{puuid: "P-FIND"} =
                   @store.find_tracked_player("faker fan", "euw", "euw1")

          assert @store.find_tracked_player("Faker Fan", "EUW", "na1") == nil
          assert @store.find_tracked_player("Someone", "EUW", "euw1") == nil
        end

        test "list sorted by puuid, optionally filtered by auto_sync" do
          for puuid <- ["P3", "P1", "P2"],
              do: @store.upsert_tracked_player(%TrackedPlayer{puuid: puuid, platform: "euw1"})

          @store.update_tracked_player("P2", %{auto_sync: true})

          assert Enum.map(@store.list_tracked_players([]), & &1.puuid) == ["P1", "P2", "P3"]
          assert [%TrackedPlayer{puuid: "P2"}] = @store.list_tracked_players(auto_sync: true)

          assert Enum.map(@store.list_tracked_players(auto_sync: false), & &1.puuid) ==
                   ["P1", "P3"]
        end
      end
    end
  end
end
