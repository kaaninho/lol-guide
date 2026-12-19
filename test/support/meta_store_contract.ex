defmodule ElixirLolCode.MetaStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.MetaStore`-Adapter.

      use ElixirLolCode.MetaStoreContract, store: ElixirLolCode.Adapters.MetaStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig.
  """

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Increment, MatchupStat}

      @meta_store unquote(store)

      defp meta_increment(match_id, opts \\ []) do
        patch = Keyword.get(opts, :patch, "16.24")
        tier = Keyword.get(opts, :tier, "GOLD")
        win = Keyword.get(opts, :win, 1)

        %Increment{
          match_id: match_id,
          patch: patch,
          tier: tier,
          champion_stats: [
            %ChampionStat{
              patch: patch,
              tier: tier,
              champion: "Yasuo",
              role: "MIDDLE",
              games: 1,
              wins: win,
              kills: 5,
              deaths: 2,
              assists: 3,
              physical_share: 0.75,
              magic_share: 0.05,
              true_share: 0.2
            },
            %ChampionStat{
              patch: patch,
              tier: tier,
              champion: "Zed",
              role: "MIDDLE",
              games: 1,
              wins: 1 - win,
              physical_share: 1.0
            }
          ],
          matchups: [
            %MatchupStat{
              patch: patch,
              tier: tier,
              champion: "Yasuo",
              role: "MIDDLE",
              opponent: "Zed",
              games: 1,
              wins: win,
              timeline_games_10: 1,
              timeline_games_15: 0,
              gold_diff_10: 250,
              cs_diff_10: -4,
              xp_diff_10: 120
            },
            %MatchupStat{
              patch: patch,
              tier: tier,
              champion: "Zed",
              role: "MIDDLE",
              opponent: "Yasuo",
              games: 1,
              wins: 1 - win,
              timeline_games_10: 1,
              gold_diff_10: -250,
              cs_diff_10: 4,
              xp_diff_10: -120
            }
          ],
          builds: [
            %BuildStat{
              patch: patch,
              tier: tier,
              champion: "Yasuo",
              role: "MIDDLE",
              kind: :core,
              key: "3153-6673-3031",
              games: 1,
              wins: win
            },
            %BuildStat{
              patch: patch,
              tier: tier,
              champion: "Yasuo",
              role: "MIDDLE",
              kind: :core,
              key: "3153-6673-3031",
              opponent: "Zed",
              games: 1,
              wins: win
            },
            %BuildStat{
              patch: patch,
              tier: tier,
              champion: "Yasuo",
              role: "MIDDLE",
              kind: :skill_order,
              key: "Q>E>W",
              games: 1,
              wins: win
            }
          ]
        }
      end

      describe "contract: meta store" do
        test "ingest/1 stores rows that read back unchanged" do
          assert :ok = @meta_store.ingest(meta_increment("EUW1_1"))

          assert [%ChampionStat{} = yasuo] = @meta_store.champion_stats(champion: "Yasuo")

          assert yasuo == %ChampionStat{
                   patch: "16.24",
                   tier: "GOLD",
                   champion: "Yasuo",
                   role: "MIDDLE",
                   games: 1,
                   wins: 1,
                   kills: 5,
                   deaths: 2,
                   assists: 3,
                   physical_share: 0.75,
                   magic_share: 0.05,
                   true_share: 0.2
                 }

          assert [
                   %MatchupStat{
                     gold_diff_10: 250,
                     cs_diff_10: -4,
                     xp_diff_10: 120,
                     timeline_games_10: 1,
                     timeline_games_15: 0
                   }
                 ] =
                   @meta_store.matchup_stats(champion: "Yasuo", opponent: "Zed")

          assert [%BuildStat{kind: :skill_order, key: "Q>E>W", opponent: "", games: 1, wins: 1}] =
                   @meta_store.build_stats(champion: "Yasuo", kind: :skill_order)
        end

        test "ingest/1 adds counters of further games to the same rows" do
          :ok = @meta_store.ingest(meta_increment("EUW1_1", win: 1))
          :ok = @meta_store.ingest(meta_increment("EUW1_2", win: 0))

          assert [%ChampionStat{games: 2, wins: 1, kills: 10, deaths: 4} = yasuo] =
                   @meta_store.champion_stats(champion: "Yasuo")

          assert_in_delta yasuo.physical_share, 1.5, 1.0e-9

          assert [%MatchupStat{games: 2, wins: 1, gold_diff_10: 500, timeline_games_10: 2}] =
                   @meta_store.matchup_stats(champion: "Yasuo", opponent: "Zed")
        end

        test "ingest/1 of a known match id changes nothing" do
          :ok = @meta_store.ingest(meta_increment("EUW1_1"))
          assert :duplicate = @meta_store.ingest(meta_increment("EUW1_1"))

          assert [%ChampionStat{games: 1}] = @meta_store.champion_stats(champion: "Yasuo")
          assert @meta_store.patch_summary() == [%{patch: "16.24", tier: "GOLD", games: 1}]
        end

        test "seen_match_ids/1 and patch_summary/0" do
          assert @meta_store.seen_match_ids(["EUW1_1"]) == MapSet.new()
          assert @meta_store.patch_summary() == []

          :ok = @meta_store.ingest(meta_increment("EUW1_1"))
          :ok = @meta_store.ingest(meta_increment("EUW1_2", tier: "SILVER"))
          :ok = @meta_store.ingest(meta_increment("EUW1_3", tier: "SILVER", patch: "16.23"))

          assert @meta_store.seen_match_ids(["EUW1_1", "EUW1_3", "EUW1_9"]) ==
                   MapSet.new(["EUW1_1", "EUW1_3"])

          assert Enum.sort_by(@meta_store.patch_summary(), &{&1.patch, &1.tier}) == [
                   %{patch: "16.23", tier: "SILVER", games: 1},
                   %{patch: "16.24", tier: "GOLD", games: 1},
                   %{patch: "16.24", tier: "SILVER", games: 1}
                 ]
        end

        test "filters by patches, tiers, role, opponent and kind" do
          :ok = @meta_store.ingest(meta_increment("EUW1_1"))
          :ok = @meta_store.ingest(meta_increment("EUW1_2", tier: "SILVER"))
          :ok = @meta_store.ingest(meta_increment("EUW1_3", patch: "16.23"))

          assert length(@meta_store.champion_stats(champion: "Yasuo")) == 3
          assert length(@meta_store.champion_stats(champion: "Yasuo", patches: ["16.24"])) == 2
          assert length(@meta_store.champion_stats(champion: "Yasuo", tiers: ["SILVER"])) == 1
          assert length(@meta_store.champion_stats(patches: ["16.24"], tiers: ["GOLD"])) == 2
          assert @meta_store.champion_stats(role: "TOP") == []

          assert length(@meta_store.build_stats(champion: "Yasuo", kind: :core, opponent: "")) ==
                   3

          assert length(@meta_store.build_stats(champion: "Yasuo", kind: :core, opponent: "Zed")) ==
                   3

          assert length(@meta_store.build_stats(champion: "Yasuo", kind: :core)) == 6
        end

        test "delete_patches/1 removes rows and match ids of the given patches only" do
          :ok = @meta_store.ingest(meta_increment("EUW1_1", patch: "16.22"))
          :ok = @meta_store.ingest(meta_increment("EUW1_2", patch: "16.23", tier: "SILVER"))
          :ok = @meta_store.ingest(meta_increment("EUW1_3", patch: "16.24"))
          :ok = @meta_store.ingest(meta_increment("EUW1_4", patch: "16.24", tier: "SILVER"))

          assert {:ok, 0} = @meta_store.delete_patches([])
          assert {:ok, 2} = @meta_store.delete_patches(["16.22", "16.23", "15.1"])

          assert @meta_store.seen_match_ids(["EUW1_1", "EUW1_2", "EUW1_3", "EUW1_4"]) ==
                   MapSet.new(["EUW1_3", "EUW1_4"])

          assert Enum.map(@meta_store.patch_summary(), & &1.patch) |> Enum.uniq() == ["16.24"]

          for rows <- [
                @meta_store.champion_stats([]),
                @meta_store.matchup_stats([]),
                @meta_store.build_stats([])
              ] do
            assert rows != []
            assert Enum.all?(rows, &(&1.patch == "16.24"))
          end

          # gelöschte Spiele lassen sich wieder zählen
          assert :ok = @meta_store.ingest(meta_increment("EUW1_1", patch: "16.22"))
        end

        test "storage/0 reports the file size and rows per table" do
          empty = @meta_store.storage()
          assert is_integer(empty.db_bytes) and empty.db_bytes >= 0

          assert empty.rows == %{
                   seen_matches: 0,
                   champion_stats: 0,
                   matchup_stats: 0,
                   build_stats: 0
                 }

          :ok = @meta_store.ingest(meta_increment("EUW1_1"))
          :ok = @meta_store.ingest(meta_increment("EUW1_2", patch: "16.23"))

          %{rows: rows} = @meta_store.storage()
          assert rows.seen_matches == 2
          assert rows.champion_stats == length(@meta_store.champion_stats([]))
          assert rows.matchup_stats == length(@meta_store.matchup_stats([]))
          assert rows.build_stats == length(@meta_store.build_stats([]))
        end
      end
    end
  end
end
