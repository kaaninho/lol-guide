defmodule ElixirLolCode.ItemAdvice.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Adapters.{GameDataFake, LiveClientFake}
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.EnemyTeam.Core, as: EnemyTeamCore
  alias ElixirLolCode.ItemAdvice.{Advice, Core, Hint, Purchase, Recommendation}
  alias ElixirLolCode.LiveClient.Core, as: LiveCore
  alias ElixirLolCode.LiveClient.{Player, Snapshot}
  alias ElixirLolCode.Meta.{BuildRow, BuildsView, Source}
  alias ElixirLolCode.StaticData.Core, as: StaticCore

  @ludens 6655
  @shadowflame 4645
  @rabadon 3089
  @zhonya 3157
  @rod 1058
  @wand 1026
  @tome 1052
  @orb 3916
  @morello 3165

  setup_all do
    {:ok, raw_items} = GameDataFake.items("16.24.1")
    {:ok, raw_champions} = GameDataFake.champions("16.24.1")

    %{
      items: StaticCore.items_from_item_json(raw_items),
      champions: StaticCore.champions_from_json(raw_champions)
    }
  end

  defp build(n, purchases, win, champion \\ "Ahri") do
    %PlayerBuild{
      match_id: "EUW1_#{n}",
      puuid: "PUUID-ME",
      champion_name: champion,
      win: win,
      patch: "16.24",
      item_purchases: purchases
    }
  end

  defp player(champion_id, items \\ [], name \\ nil) do
    %Player{
      team: :chaos,
      champion_id: champion_id,
      champion_name: name || champion_id,
      items: items
    }
  end

  defp source(games) do
    %Source{patches: ["16.24"], tiers: ~w(SILVER GOLD), games: games, min_games: 30}
  end

  defp meta_row(key, games, wins),
    do: %BuildRow{kind: :core, key: key, games: games, wins: wins, low_sample: games < 10}

  defp meta_view do
    %BuildsView{
      champion: "Ahri",
      role: "MIDDLE",
      source: source(450),
      rows: %{
        core: [
          meta_row([@ludens, @shadowflame, @rabadon], 300, 160),
          meta_row([@shadowflame, @ludens, @zhonya], 100, 45),
          meta_row([@ludens, @zhonya, @rabadon], 50, 30)
        ]
      }
    }
  end

  defp paths(builds, items) do
    for b <- builds, do: {ElixirLolCode.Builds.Core.finished_items(b, items), b.win}
  end

  describe "next_item_rows/4" do
    test "prefix paths (order-insensitive) ranked by cautious win rate", %{items: items} do
      builds =
        for(n <- 1..3, do: build(n, [1056, @ludens, 3020, @shadowflame, @rabadon], true)) ++
          [
            build(4, [@shadowflame, @ludens, @zhonya], true),
            build(5, [@shadowflame, @ludens, @zhonya], false),
            build(6, [@shadowflame, @ludens, @zhonya], false),
            build(7, [@ludens, @zhonya, @shadowflame], true),
            build(8, [@ludens], true)
          ]

      assert {:win_rate, [rabadon, zhonya]} =
               Core.next_item_rows(paths(builds, items), [@shadowflame, @ludens], items)

      assert %{key: @rabadon, label: "Rabadons Todeshaube", games: 3, wins: 3, low_sample: false} =
               rabadon

      assert rabadon.win_rate == 100.0
      assert rabadon.confidence > zhonya.confidence
      assert %{key: @zhonya, games: 3, wins: 1} = zhonya
    end

    test "trusted candidates come before low-sample ones", %{items: items} do
      builds =
        for(n <- 1..3, do: build(n, [@ludens, @zhonya], n != 1)) ++
          [build(4, [@ludens, @rabadon], true)]

      assert {:win_rate, [%{key: @zhonya}, %{key: @rabadon, low_sample: true}]} =
               Core.next_item_rows(paths(builds, items), [@ludens], items)
    end

    test "too few games: the most frequent next step", %{items: items} do
      builds = [
        build(1, [@ludens, @zhonya], false),
        build(2, [@ludens, @zhonya], false),
        build(3, [@ludens, @rabadon], true)
      ]

      assert {:frequency, [%{key: @zhonya, games: 2}, %{key: @rabadon}]} =
               Core.next_item_rows(paths(builds, items), [@ludens], items)
    end

    test "no matching start: paths containing the owned items, then popular items",
         %{items: items} do
      builds = [
        build(1, [@ludens, @zhonya, @shadowflame], true),
        build(2, [@rabadon, @ludens], true),
        build(3, [@rabadon, @shadowflame], false)
      ]

      assert {:relaxed, [%{key: @ludens, games: 1}]} =
               Core.next_item_rows(paths(builds, items), [@zhonya], items)

      assert {:popular, [%{key: @ludens, games: 2, wins: 2} | _]} =
               Core.next_item_rows(paths(builds, items), [@orb], items)

      assert {:none, []} = Core.next_item_rows([], [], items)
    end

    test "no owned items: first items of the paths", %{items: items} do
      builds = for n <- 1..3, do: build(n, [@ludens, @zhonya], true)

      assert {:win_rate, [%{key: @ludens, games: 3}]} =
               Core.next_item_rows(paths(builds, items), [], items)
    end
  end

  describe "purchase_plan/4" do
    test "own components are credited, the rest is bought greedily", %{items: items} do
      # Rabadon = 1550 + Stab (besessen) + Zauberstab 850
      assert {2400, false, [%Purchase{item_id: @wand, name: "Explosionszauberstab", cost: 850}]} =
               Core.purchase_plan(@rabadon, [@ludens, @rod], 1300, items)

      assert {2400, true, [%Purchase{item_id: @rabadon, cost: 2400}]} =
               Core.purchase_plan(@rabadon, [@rod], 2400, items)

      assert {3600, false, []} = Core.purchase_plan(@rabadon, [], 300, items)
    end

    test "largest component first, then what still fits", %{items: items} do
      assert {3200, false, [%Purchase{item_id: @rod, cost: 1200}]} =
               Core.purchase_plan(@shadowflame, [], 1500, items)

      assert {3200, false, [%Purchase{item_id: @rod}, %Purchase{item_id: @tome}]} =
               Core.purchase_plan(@shadowflame, [], 1650, items)
    end

    test "too expensive components are split into their sub-components" do
      items = %{
        1 => %{name: "A", gold: 1200, base: 500, from: [2]},
        2 => %{name: "B", gold: 700, base: 300, from: [3]},
        3 => %{name: "C", gold: 400, base: 400, from: []}
      }

      assert {1200, false, [%Purchase{item_id: 3, name: "C", cost: 400}]} =
               Core.purchase_plan(1, [], 500, items)

      # zwei gleiche Komponenten: nur eine besessen
      items = Map.put(items, 4, %{name: "D", gold: 1100, base: 300, from: [3, 3]})
      assert {700, false, [%Purchase{item_id: 3}]} = Core.purchase_plan(4, [3], 450, items)
    end

    test "unknown or missing target", %{items: items} do
      assert Core.purchase_plan(nil, [], 1000, items) == {nil, false, []}
      assert Core.purchase_plan(999_999, [], 1000, items) == {nil, false, []}
    end
  end

  describe "hints/4" do
    test "anti-heal against a healing champion, item by own class", ctx do
      assert [%Hint{kind: :anti_heal, item_id: @orb, item_name: "Vergessenheitskugel"} = hint] =
               Core.hints(player("Ahri"), [player("Soraka")], ctx.items, ctx.champions)

      assert hint.reason == "Heilung im Gegnerteam: Soraka (Heilung im Kit)."
    end

    test "anti-heal needs two lifesteal holders and is skipped when owned", ctx do
      one = [player("Zed", [3072]), player("Garen")]
      two = [player("MonkeyKing", [3072], "Wukong"), player("Naafiri", [3072])]

      assert Core.hints(player("Ahri"), one, ctx.items, ctx.champions) == []

      assert [%Hint{kind: :anti_heal, reason: reason}] =
               Core.hints(player("Ahri"), two, ctx.items, ctx.champions)

      assert reason =~ "Wukong und Naafiri (Lebensraub-Items)"
      assert Core.hints(player("Ahri", [@orb]), two, ctx.items, ctx.champions) == []
    end

    test "armor against a mostly physical team", ctx do
      enemies = Enum.map(~w(Zed Garen Jinx LeeSin Lux), &player/1)

      assert [%Hint{kind: :armor, title: "Rüstung", item_id: @zhonya} = hint] =
               Core.hints(player("Ahri"), enemies, ctx.items, ctx.champions)

      assert hint.reason ==
               "4 von 5 Gegnern machen überwiegend körperlichen Schaden (Zed, Garen, Jinx und LeeSin)."

      assert Core.hints(player("Ahri", [@zhonya]), enemies, ctx.items, ctx.champions) == []
    end

    test "magic resist against a mostly magic team; item only if in the catalog", ctx do
      enemies = Enum.map(~w(Lux AurelionSol Chogath Thresh Zed), &player/1)

      assert [%Hint{kind: :magic_resist, item_id: nil, reason: reason}] =
               Core.hints(player("Ahri"), enemies, ctx.items, ctx.champions)

      assert reason =~ "4 von 5 Gegnern machen überwiegend magischen Schaden"
    end

    test "balanced or unknown teams give no damage hint", ctx do
      balanced = Enum.map(~w(Zed Garen Lux AurelionSol Thresh), &player/1)
      assert Core.hints(player("Ahri"), balanced, ctx.items, ctx.champions) == []

      unknown = Enum.map(~w(Zed Garen Unknown1 Unknown2 Unknown3), &player/1)
      assert Core.hints(player("Ahri"), unknown, ctx.items, ctx.champions) == []
    end

    test "real damage profiles from stored games beat the Data Dragon rating", ctx do
      # Laut Data Dragon körperlich (Zed, Garen, Jinx, LeeSin) …
      enemies = Enum.map(~w(Zed Garen Jinx LeeSin Lux), &player/1)

      # … laut gespeicherten Spielen machen Garen und Jinx aber magischen Schaden
      real =
        EnemyTeamCore.damage_profiles(
          for name <- ~w(Garen Jinx), _ <- 1..5 do
            %{champion_name: name, physical: 100, magic: 900, true_damage: 0}
          end
        )

      assert [%Hint{kind: :armor}] = Core.hints(player("Ahri"), enemies, ctx.items, ctx.champions)
      assert Core.hints(player("Ahri"), enemies, ctx.items, ctx.champions, real) == []

      # Zu wenige Spiele → weiter Data Dragon
      few =
        EnemyTeamCore.damage_profiles(
          for name <- ~w(Garen Jinx), _ <- 1..4 do
            %{champion_name: name, physical: 100, magic: 900, true_damage: 0}
          end
        )

      assert [%Hint{kind: :armor}] =
               Core.hints(player("Ahri"), enemies, ctx.items, ctx.champions, few)
    end

    test "meta damage profiles count like real ones", ctx do
      enemies = Enum.map(~w(Zed Garen Jinx LeeSin Lux), &player/1)

      meta =
        EnemyTeamCore.with_meta(%{}, %{
          "garen" => %ElixirLolCode.Meta.DamageShare{
            champion: "Garen",
            magic: 0.9,
            physical: 0.1,
            games: 300
          },
          "jinx" => %ElixirLolCode.Meta.DamageShare{
            champion: "Jinx",
            magic: 0.9,
            physical: 0.1,
            games: 300
          }
        })

      assert Core.hints(player("Ahri"), enemies, ctx.items, ctx.champions, meta) == []
    end

    test "at most two hints; without own profile no item", ctx do
      enemies = Enum.map(~w(Soraka Zed Garen Jinx LeeSin), &player/1)

      assert [%Hint{kind: :anti_heal}, %Hint{kind: :armor}] =
               Core.hints(player("Ahri"), enemies, ctx.items, ctx.champions)

      assert [%Hint{item_id: nil}, %Hint{item_id: nil}] =
               Core.hints(player("Mystery"), enemies, ctx.items, ctx.champions)
    end
  end

  test "champion_class/1" do
    assert Core.champion_class(%{tags: ["Tank", "Mage"], attack: 3, magic: 7}) == :tank
    assert Core.champion_class(%{tags: ["Mage"], attack: 3, magic: 8}) == :ap
    assert Core.champion_class(%{tags: ["Fighter", "Tank"], attack: 8, magic: 2}) == :ad
    assert Core.champion_class(nil) == nil
  end

  describe "advise/2" do
    test "the fixture game: next item, hint and what to buy now", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())

      builds =
        for(n <- 1..3, do: build(n, [@ludens, @shadowflame, @rabadon], true)) ++
          [build(4, [@ludens, @zhonya], false), build(5, [@zhonya], true, "Lux")]

      assert {:ok, %Advice{} = advice} =
               Core.advise(
                 Map.merge(ctx, %{snapshot: snapshot, builds: builds, version: "16.24.1"})
               )

      assert advice.champion_id == "Ahri"
      assert advice.owned_finished == [@ludens, @shadowflame]
      assert advice.basis == :win_rate
      assert %{key: @rabadon, games: 3} = advice.next_item
      assert advice.alternatives == []
      assert advice.champion_games == 4
      assert advice.gold == 1300
      assert advice.target_cost == 2400
      refute advice.complete_now?
      assert [%Purchase{item_id: @wand, cost: 850}] = advice.buy_now
      assert advice.version == "16.24.1"

      # Wukong und Naafiri mit Blutdürster; Schaden gemischt (Naafiri unbekannt)
      assert [%Hint{kind: :anti_heal, item_id: @orb}] = advice.hints

      # situativ: Morellonomicon gegen die Blutdürster, Zhonya gegen Zeds/Lux' Burst
      by_item = Map.new(advice.situational, &{&1.item_id, &1})
      assert %Recommendation{need: :anti_heal, reason: heal} = by_item[@morello]
      assert heal =~ "Schwere Wunden gegen Naafiri und Wukong (Lebensraub-Items"
      assert %Recommendation{reason: burst, champions: champions} = by_item[@zhonya]
      assert burst =~ "Burst von Zed und Lux"
      assert "Zed" in Enum.map(champions, & &1.champion_id)
      refute Enum.any?(advice.situational, &(&1.item_id in [@ludens, @shadowflame]))
    end

    test "without own games: no recommendation, hints still work", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())

      assert {:ok, %Advice{next_item: nil, basis: :none, buy_now: [], target_cost: nil} = advice} =
               Core.advise(Map.merge(ctx, %{snapshot: snapshot, builds: []}))

      assert [%Hint{}] = advice.hints
    end

    test "thin own data: next item from the meta core paths", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())
      builds = [build(1, [@ludens, @shadowflame, @zhonya], true)]

      assert {:ok, %Advice{basis: :meta, meta_source: %Source{games: 450}} = advice} =
               Core.advise(
                 Map.merge(ctx, %{snapshot: snapshot, builds: builds, meta_builds: meta_view()})
               )

      assert %{key: @rabadon, games: 300, wins: 160, low_sample: false} = advice.next_item
      assert [%{key: @zhonya, games: 100}] = advice.alternatives
      assert advice.champion_games == 1
      assert advice.target_cost == 2400
    end

    test "enough own games with a trusted win rate keep the own recommendation", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())
      builds = for n <- 1..10, do: build(n, [@ludens, @shadowflame, @zhonya], true)

      assert {:ok, %Advice{basis: :win_rate, meta_source: nil, next_item: %{key: @zhonya}}} =
               Core.advise(
                 Map.merge(ctx, %{snapshot: snapshot, builds: builds, meta_builds: meta_view()})
               )
    end

    test "meta cores against the lane opponent when there are enough games", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())

      view = %{
        meta_view()
        | opponent: "Zed",
          opponent_source: source(40),
          vs_opponent: %{core: [meta_row([@ludens, @shadowflame, @zhonya], 40, 25)]}
      }

      assert {:ok, %Advice{basis: :meta, next_item: %{key: @zhonya}, meta_source: %{games: 40}}} =
               Core.advise(Map.merge(ctx, %{snapshot: snapshot, builds: [], meta_builds: view}))

      few = %{view | opponent_source: %{source(12) | low_sample?: true}}

      assert {:ok, %Advice{next_item: %{key: @rabadon}}} =
               Core.advise(Map.merge(ctx, %{snapshot: snapshot, builds: [], meta_builds: few}))
    end

    test "no matching meta path keeps the own fallback", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())
      view = %{meta_view() | rows: %{core: [meta_row([@zhonya, @rabadon, @ludens], 50, 25)]}}

      assert {:ok, %Advice{basis: :none, meta_source: nil}} =
               Core.advise(Map.merge(ctx, %{snapshot: snapshot, builds: [], meta_builds: view}))
    end

    test "reasons for an own win-rate pick: share, path order, components", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())

      builds =
        for(n <- 1..3, do: build(n, [@ludens, @shadowflame, @rabadon], true)) ++
          [build(4, [@ludens, @zhonya], false)]

      {:ok, advice} =
        Core.advise(Map.merge(ctx, %{snapshot: snapshot, builds: builds}))

      assert advice.next_tier == :standard

      assert advice.next_reasons == [
               "In allen 3 deiner Ahri-Spiele mit diesem Anfang als 3. Item gekauft – " <>
                 "Winrate 100 % (vorsichtig 44 %).",
               "Nächster Schritt deines Kaufpfads: Ludens Begleiter → Schattenflamme → " <>
                 "Rabadons Todeshaube.",
               "Du hast schon Unnötig großer Stab – noch 2.400 Gold."
             ]
    end

    test "reasons name the best of several candidates and situational support", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())

      builds =
        for(n <- 1..10, do: build(n, [@shadowflame, @ludens, @zhonya], n < 8)) ++
          for n <- 11..14, do: build(n, [@ludens, @shadowflame, @rabadon], n < 13)

      {:ok, advice} = Core.advise(Map.merge(ctx, %{snapshot: snapshot, builds: builds}))

      assert %{key: @zhonya} = advice.next_item
      assert [share, path, support] = advice.next_reasons

      assert share ==
               "In 10 von 14 deiner Ahri-Spiele mit diesem Anfang als 3. Item gekauft – " <>
                 "Winrate 70 % (vorsichtig 40 %). Beste vorsichtige Winrate von 2 Möglichkeiten."

      # häufigste Reihenfolge der passenden Pfade
      assert path ==
               "Nächster Schritt deines Kaufpfads: Schattenflamme → Ludens Begleiter → " <>
                 "Zhonyas Stundenglas."

      zhonya = Enum.find(advice.situational, &(&1.item_id == @zhonya))
      assert support == "Passt auch zum Gegnerteam: " <> zhonya.reason
    end

    test "reasons for few own games: most frequent step, tentative", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())

      builds = [
        build(1, [@ludens, @shadowflame, @zhonya], false),
        build(2, [@ludens, @shadowflame, @zhonya], true),
        build(3, [@shadowflame, @ludens, @rabadon], true)
      ]

      {:ok, advice} = Core.advise(Map.merge(ctx, %{snapshot: snapshot, builds: builds}))

      assert advice.basis == :frequency
      assert advice.next_tier == :tentative

      assert hd(advice.next_reasons) ==
               "Dein häufigstes 3. Item mit Ahri nach diesem Anfang (2 von 3 Spielen, " <>
                 "Winrate 50 %) – für eine sichere Winrate noch zu wenige Spiele."
    end

    test "reasons for relaxed and popular picks mention the own items", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())

      builds = [
        build(1, [@ludens, @zhonya, @shadowflame], true),
        build(2, [@rabadon, @ludens], true),
        build(3, [@rabadon, @shadowflame], false)
      ]

      relaxed = %{snapshot | me: %{snapshot.me | items: [@zhonya]}}
      {:ok, advice} = Core.advise(Map.merge(ctx, %{snapshot: relaxed, builds: builds}))

      assert advice.basis == :relaxed
      assert advice.next_tier == :tentative

      assert advice.next_reasons == [
               "Kein eigenes Ahri-Spiel mit genau diesem Anfang – in 1 Spiel mit " <>
                 "Zhonyas Stundenglas kam es als nächstes fertiges Item (Winrate 100 %)."
             ]

      popular = %{snapshot | me: %{snapshot.me | items: [@morello]}}
      {:ok, advice} = Core.advise(Map.merge(ctx, %{snapshot: popular, builds: builds}))

      assert advice.basis == :popular

      assert hd(advice.next_reasons) ==
               "Deine fertigen Items passen zu keinem eigenen Kaufpfad – dein häufigstes noch " <>
                 "fehlendes Item mit Ahri (in 2 von 3 Spielen, Winrate 100 %)."
    end

    test "reasons for meta picks: share, tiers, opponent and thin own data", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())
      builds = [build(1, [@ludens, @shadowflame, @zhonya], true)]

      {:ok, advice} =
        Core.advise(
          Map.merge(ctx, %{snapshot: snapshot, builds: builds, meta_builds: meta_view()})
        )

      assert advice.next_tier == :standard

      assert [
               "Häufigstes 3. Item im Meta (Silber/Gold): 75 % der 400 Spiele mit diesem " <>
                 "Anfang, Winrate 53 %. Du hast erst 1 eigenes Spiel mit Ahri.",
               "Nächster Schritt des Meta-Kaufpfads: Ludens Begleiter → Schattenflamme → " <>
                 "Rabadons Todeshaube.",
               "Du hast schon Unnötig großer Stab – noch 2.400 Gold."
             ] = advice.next_reasons

      view = %{
        meta_view()
        | opponent: "Zed",
          opponent_source: source(40),
          vs_opponent: %{core: [meta_row([@ludens, @shadowflame, @zhonya], 40, 25)]}
      }

      {:ok, advice} =
        Core.advise(Map.merge(ctx, %{snapshot: snapshot, builds: [], meta_builds: view}))

      assert hd(advice.next_reasons) ==
               "Häufigstes 3. Item im Meta (Silber/Gold, gegen Zed): 100 % der 40 Spiele mit " <>
                 "diesem Anfang, Winrate 63 %. Noch keine eigenen Spiele mit Ahri."
    end

    test "no next item: no reasons, no tier", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())
      {:ok, advice} = Core.advise(Map.merge(ctx, %{snapshot: snapshot, builds: []}))
      assert advice.next_reasons == []
      assert advice.next_tier == nil
    end

    test "one buy-now decision with the standard follow-up in the plan", ctx do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())
      builds = for n <- 1..3, do: build(n, [@ludens, @shadowflame, @rabadon, @zhonya], true)

      {:ok, advice} = Core.advise(Map.merge(ctx, %{snapshot: snapshot, builds: builds}))

      assert %{key: @rabadon} = advice.next_item
      assert %{key: @zhonya} = advice.follow_up

      assert %{item_id: @rabadon, source: :standard, mode: :standard} = advice.decision

      assert "Rabadons Todeshaube (dein Standard, 100 % in 3 Spielen)" <> _ =
               advice.decision.reason

      assert hd(advice.decision.plan).item_id == @rabadon
      assert length(advice.decision.plan) in 2..3
      assert advice.decision.cost == 2400

      assert advice.decision.purchase_line ==
               "Du hast 1.300 Gold – kauf jetzt Explosionszauberstab für 850 Gold."
    end

    test "owned_components/3 credits components like purchase_plan/4", %{items: items} do
      assert [%Purchase{item_id: @rod, name: "Unnötig großer Stab"}] =
               Core.owned_components(@rabadon, [@ludens, @rod], items)

      assert Core.owned_components(@rabadon, [], items) == []
      assert Core.owned_components(nil, [@rod], items) == []
    end

    test "lane/1 takes the position of the player and the single enemy on it" do
      {:ok, snapshot} = LiveCore.snapshot(LiveClientFake.fixture())
      assert Core.lane(snapshot) == {"MIDDLE", "Zed"}
      assert Core.lane(%{snapshot | me: %{snapshot.me | position: ""}}) == {nil, nil}
      assert Core.lane(%{snapshot | enemies: []}) == {"MIDDLE", nil}
    end

    test "without own player" do
      assert Core.advise(%{snapshot: %Snapshot{}, builds: [], items: %{}, champions: %{}}) ==
               {:error, :no_player}
    end
  end
end
