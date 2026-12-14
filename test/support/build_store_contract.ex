defmodule ElixirLolCode.BuildStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.BuildStore`-Adapter.

      use ElixirLolCode.BuildStoreContract, store: ElixirLolCode.Adapters.BuildStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig
  (Ecto-Sandbox bzw. `BuildStoreMemory.reset/0` im `setup`).
  """

  alias ElixirLolCode.Builds.PlayerBuild

  @doc "Ein vollständig gefüllter Build (Teemo gegen Mordekaiser auf Top)."
  def build(attrs \\ []) do
    struct!(
      %PlayerBuild{
        match_id: "EUW1_1",
        puuid: "PUUID-ME",
        champion_name: "Teemo",
        opponent_champion_name: "Mordekaiser",
        team_position: "TOP",
        win: true,
        patch: "16.24",
        ended_at: ~U[2026-12-01 20:00:00.123Z],
        keystone: 8112,
        primary_style: 8100,
        secondary_style: 8200,
        items: [3115, 3020, 4645],
        item_purchases: [1056, 2003, 3115, 3020, 4645],
        summoner_spells: [4, 14],
        skill_order: ~w(Q E W Q Q R)
      },
      attrs
    )
  end

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      import ElixirLolCode.BuildStoreContract, only: [build: 0, build: 1]

      @store unquote(store)

      describe "BuildStore contract" do
        test "stores and reads builds with all fields" do
          original = build()
          assert :ok = @store.store_builds([original])

          assert [stored] = @store.builds("PUUID-ME", [])
          assert stored == original
        end

        test "derived_match_ids/1 is per player" do
          :ok =
            @store.store_builds([
              build(match_id: "A"),
              build(match_id: "B"),
              build(match_id: "A", puuid: "PUUID-OTHER")
            ])

          assert @store.derived_match_ids("PUUID-ME") == MapSet.new(["A", "B"])
          assert @store.derived_match_ids("PUUID-OTHER") == MapSet.new(["A"])
          assert @store.derived_match_ids("NOBODY") == MapSet.new()
        end

        test "store_builds/1 replaces existing rows and accepts an empty list" do
          :ok = @store.store_builds([build(win: true, items: [1])])
          :ok = @store.store_builds([build(win: false, items: [2, 3])])
          assert :ok = @store.store_builds([])

          assert [%PlayerBuild{win: false, items: [2, 3]}] = @store.builds("PUUID-ME", [])
        end

        test "builds/2 sorts newest first and filters by own champion" do
          :ok =
            @store.store_builds([
              build(match_id: "OLD", ended_at: ~U[2026-11-01 10:00:00.000Z]),
              build(match_id: "NEW", ended_at: ~U[2026-12-02 10:00:00.000Z]),
              build(
                match_id: "MID",
                ended_at: ~U[2026-11-15 10:00:00.000Z],
                champion_name: "Kennen"
              ),
              build(match_id: "X", puuid: "PUUID-OTHER")
            ])

          assert @store.builds("PUUID-ME", []) |> Enum.map(& &1.match_id) == ["NEW", "MID", "OLD"]

          assert @store.builds("PUUID-ME", champion_name: "Teemo") |> Enum.map(& &1.match_id) ==
                   ["NEW", "OLD"]

          assert @store.builds("NOBODY", []) == []
        end

        test "nil fields and empty lists survive" do
          original =
            build(
              opponent_champion_name: nil,
              keystone: nil,
              primary_style: nil,
              secondary_style: nil,
              ended_at: nil,
              item_purchases: [],
              skill_order: []
            )

          :ok = @store.store_builds([original])
          assert [^original] = @store.builds("PUUID-ME", [])
        end
      end
    end
  end
end
