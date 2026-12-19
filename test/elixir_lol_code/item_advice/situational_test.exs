defmodule ElixirLolCode.ItemAdvice.SituationalTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.ItemAdvice.{EnemyThreat, Recommendation, Situational, ThreatProfile}
  alias ElixirLolCode.LiveClient.{Player, Snapshot}
  alias ElixirLolCode.Meta.{BuildRow, BuildsView, Source}

  @mortal 3033
  @dominik 3036
  @zhonya 3157
  @morello 3165
  @void 3135
  @rabadon 3089
  @mercurial 3139
  @thornmail 3075
  @liandry 6653
  @treads 3111
  @steelcaps 3047
  @sorc_shoes 3020
  @bloodthirster 3072
  @randuin 3143
  @sunfire 3068
  @spirit 3065

  defp item(name, gold, tags, stats, finished) do
    %{
      name: name,
      image: "x.png",
      gold: gold,
      base: gold,
      finished: finished,
      from: [],
      into: [],
      tags: tags,
      stats: stats
    }
  end

  @items %{
    3033 => %{
      name: "Sterbliche Mahnung",
      gold: 3000,
      tags: ["Damage", "ArmorPenetration"],
      stats: %{"FlatPhysicalDamageMod" => 35}
    },
    3036 => %{
      name: "Lord Dominiks Grüße",
      gold: 3100,
      tags: ["Damage", "CriticalStrike", "ArmorPenetration"],
      stats: %{"FlatPhysicalDamageMod" => 35}
    },
    3157 => %{
      name: "Zhonyas Stundenglas",
      gold: 3250,
      tags: ["SpellDamage", "Armor"],
      stats: %{"FlatMagicDamageMod" => 105, "FlatArmorMod" => 50}
    },
    3165 => %{
      name: "Morellonomicon",
      gold: 2850,
      tags: ["SpellDamage", "Health"],
      stats: %{"FlatMagicDamageMod" => 75, "FlatHPPoolMod" => 350}
    },
    3135 => %{
      name: "Leerenstab",
      gold: 3000,
      tags: ["SpellDamage", "MagicPenetration"],
      stats: %{"FlatMagicDamageMod" => 95}
    },
    3089 => %{
      name: "Rabadons Todeshaube",
      gold: 3600,
      tags: ["SpellDamage"],
      stats: %{"FlatMagicDamageMod" => 130}
    },
    3102 => %{
      name: "Bansheeschleier",
      gold: 3000,
      tags: ["SpellDamage", "SpellBlock"],
      stats: %{"FlatMagicDamageMod" => 105, "FlatSpellBlockMod" => 40}
    },
    3139 => %{
      name: "Merkurs Krummsäbel",
      gold: 3200,
      tags: ["Damage", "SpellBlock"],
      stats: %{"FlatPhysicalDamageMod" => 40, "FlatSpellBlockMod" => 35}
    },
    3075 => %{
      name: "Dornenpanzer",
      gold: 2450,
      tags: ["Armor", "Health"],
      stats: %{"FlatArmorMod" => 75, "FlatHPPoolMod" => 150}
    },
    3065 => %{
      name: "Geistessicht",
      gold: 2900,
      tags: ["SpellBlock", "Health"],
      stats: %{"FlatSpellBlockMod" => 60, "FlatHPPoolMod" => 400}
    },
    6653 => %{
      name: "Liandrys Qual",
      gold: 3000,
      tags: ["SpellDamage", "Health"],
      stats: %{"FlatMagicDamageMod" => 60, "FlatHPPoolMod" => 300}
    },
    3143 => %{
      name: "Randuins Omen",
      gold: 2700,
      tags: ["Armor", "Health"],
      stats: %{"FlatArmorMod" => 75, "FlatHPPoolMod" => 350}
    },
    3068 => %{
      name: "Sonnenfeuer-Ägide",
      gold: 2700,
      tags: ["Armor", "Health"],
      stats: %{"FlatArmorMod" => 50, "FlatHPPoolMod" => 350}
    },
    3072 => %{
      name: "Blutdürster",
      gold: 3400,
      tags: ["Damage", "LifeSteal"],
      stats: %{"FlatPhysicalDamageMod" => 80}
    },
    3111 => %{name: "Merkurs Schuhe", gold: 1250, tags: ["Boots", "SpellBlock", "Tenacity"]},
    3047 => %{name: "Stahlkappen", gold: 1200, tags: ["Boots", "Armor"]},
    3020 => %{name: "Zauberschuhe", gold: 1100, tags: ["Boots", "MagicPenetration"]}
  }

  setup_all do
    items =
      Map.new(@items, fn {id, i} ->
        {id, item(i.name, i.gold, i.tags, Map.get(i, :stats, %{}), "Boots" not in i.tags)}
      end)

    champions = %{
      "Ahri" => champ("Ahri", ["Mage", "Assassin"], 3, 8),
      "Jinx" => champ("Jinx", ["Marksman"], 9, 4),
      "Malphite" => champ("Malphite", ["Tank", "Fighter"], 5, 7),
      "Ornn" => champ("Ornn", ["Tank", "Fighter"], 5, 3),
      "Sejuani" => champ("Sejuani", ["Tank", "Fighter"], 5, 3),
      "Soraka" => champ("Soraka", ["Support", "Mage"], 2, 7),
      "Aatrox" => champ("Aatrox", ["Fighter", "Tank"], 8, 3),
      "Zed" => champ("Zed", ["Assassin"], 9, 1),
      "Syndra" => champ("Syndra", ["Mage"], 2, 9),
      "Annie" => champ("Annie", ["Mage"], 2, 10),
      "Lux" => champ("Lux", ["Mage", "Support"], 2, 9),
      "Leona" => champ("Leona", ["Tank", "Support"], 4, 3),
      "Nautilus" => champ("Nautilus", ["Tank", "Support"], 4, 6),
      "Ashe" => champ("Ashe", ["Marksman", "Support"], 7, 2),
      "Garen" => champ("Garen", ["Fighter", "Tank"], 7, 1),
      "Jax" => champ("Jax", ["Fighter", "Assassin"], 7, 3)
    }

    %{items: items, champions: champions}
  end

  defp champ(name, tags, attack, magic),
    do: %{name: name, tags: tags, attack: attack, magic: magic, defense: 5}

  defp me(champion, items \\ []) do
    %Player{team: :order, champion_id: champion, champion_name: champion, items: items, level: 11}
  end

  defp enemy(champion, opts \\ []) do
    %Player{
      team: :chaos,
      champion_id: champion,
      champion_name: champion,
      items: Keyword.get(opts, :items, []),
      level: Keyword.get(opts, :level, 11),
      kills: Keyword.get(opts, :kills, 2),
      deaths: Keyword.get(opts, :deaths, 2),
      assists: Keyword.get(opts, :assists, 2)
    }
  end

  defp snapshot(me, enemies, opts \\ []) do
    %Snapshot{
      me: me,
      enemies: enemies,
      allies: Keyword.get(opts, :allies, []),
      current_gold: Keyword.get(opts, :gold, 500),
      level: me.level
    }
  end

  defp input(ctx, snapshot, extra \\ %{}) do
    Map.merge(%{snapshot: snapshot, items: ctx.items, champions: ctx.champions}, extra)
  end

  defp recommend(ctx, snapshot, extra \\ %{}),
    do: Situational.recommend(input(ctx, snapshot, extra))

  describe "threats/2" do
    test "reads damage, classes, healing, CC, burst and item stats per enemy", ctx do
      snap =
        snapshot(me("Jinx"), [
          enemy("Soraka"),
          enemy("Jax", items: [@bloodthirster]),
          enemy("Malphite", items: [@randuin, @thornmail]),
          enemy("Zed"),
          enemy("Syndra")
        ])

      %ThreatProfile{enemies: enemies, needs: needs} = Situational.threats(snap, input(ctx, snap))
      by_id = Map.new(enemies, &{&1.champion_id, &1})

      assert %EnemyThreat{healing: :kit, damage: :ap} = by_id["Soraka"]
      assert %EnemyThreat{healing: :items, damage: :ad} = by_id["Jax"]

      assert %EnemyThreat{tank?: true, hard_cc?: true, armor: 150, health: 500} =
               by_id["Malphite"]

      assert by_id["Zed"].burst == 1.0
      assert by_id["Syndra"].burst == 0.7
      assert by_id["Soraka"].burst == 0.0
      assert needs.anti_heal > 0
      assert needs.armor_pen > needs.magic_pen
      assert Map.keys(needs) |> Enum.sort() == Enum.sort(Map.keys(Situational.need_weights()))
    end

    test "a fed enemy weighs more (danger, capped at 2.0)", ctx do
      even = [enemy("Zed"), enemy("Garen"), enemy("Ornn"), enemy("Ashe"), enemy("Leona")]

      fed = [
        enemy("Zed", kills: 12, deaths: 1, level: 16, items: [@bloodthirster, @mortal]),
        enemy("Garen"),
        enemy("Ornn"),
        enemy("Ashe"),
        enemy("Leona")
      ]

      even_profile = Situational.threats(snapshot(me("Ahri"), even), ctx)
      fed_profile = Situational.threats(snapshot(me("Ahri"), fed), ctx)

      assert Enum.all?(even_profile.enemies, &(&1.danger == 1.0))
      zed = Enum.find(fed_profile.enemies, &(&1.champion_id == "Zed"))
      assert zed.danger > 1.25 and zed.danger <= 2.0
      assert fed_profile.needs.burst > even_profile.needs.burst
    end

    test "own anti-heal removes the need, an ally's halves it", ctx do
      enemies = [enemy("Soraka"), enemy("Aatrox")]
      base = Situational.threats(snapshot(me("Jinx"), enemies), ctx).needs.anti_heal
      own = Situational.threats(snapshot(me("Jinx", [@mortal]), enemies), ctx).needs.anti_heal

      ally =
        Situational.threats(
          snapshot(me("Jinx"), enemies, allies: [%Player{team: :order, items: [@thornmail]}]),
          ctx
        ).needs.anti_heal

      assert base == 1.0
      assert own == 0.0
      assert ally == 0.5
    end

    test "without me: empty profile", ctx do
      assert %ThreatProfile{enemies: [], needs: %{}} =
               Situational.threats(%Snapshot{me: nil}, ctx)
    end
  end

  describe "effects/2" do
    test "stats, tags and curated key effects", ctx do
      assert %{stasis: 1.0, armor: armor} = Situational.effects(@zhonya, ctx.items)
      assert_in_delta armor, 50 / 60, 0.001
      assert %{anti_heal: 1.0} = Situational.effects(@morello, ctx.items)
      assert %{armor_pen: 1.0} = Situational.effects(@dominik, ctx.items)
      assert %{tenacity: 1.0} = Situational.effects(@treads, ctx.items)
      assert Situational.effects(@rabadon, ctx.items) == %{}
    end
  end

  describe "recommend/2" do
    test "healers → anti-heal item for an AD champion, with champions and kills", ctx do
      snap =
        snapshot(me("Jinx"), [
          enemy("Soraka", kills: 3, deaths: 1),
          enemy("Aatrox", kills: 11, deaths: 2, level: 14, items: [@bloodthirster]),
          enemy("Ornn"),
          enemy("Zed"),
          enemy("Ashe")
        ])

      assert [%Recommendation{item_id: @mortal, need: :anti_heal} = rec | _] =
               recommend(ctx, snap)

      assert rec.reason ==
               "Schwere Wunden gegen Aatrox und Soraka (Heilung im Kit, zusammen 14 Kills)."

      assert Enum.map(rec.champions, & &1.champion_id) == ["Aatrox", "Soraka"]
    end

    test "healers → Morellonomicon for an AP champion", ctx do
      snap = snapshot(me("Ahri"), [enemy("Soraka"), enemy("Aatrox"), enemy("Garen")])

      assert [%Recommendation{item_id: @morello, need: :anti_heal} | _] = recommend(ctx, snap)
    end

    test "armored tanks → percent armor penetration", ctx do
      snap =
        snapshot(me("Jinx"), [
          enemy("Malphite", items: [@randuin, @thornmail]),
          enemy("Ornn", items: [@sunfire, @randuin]),
          enemy("Sejuani"),
          enemy("Ashe"),
          enemy("Jax")
        ])

      assert [%Recommendation{item_id: @dominik, need: :armor_pen} = rec | _] =
               recommend(ctx, snap)

      assert rec.reason ==
               "Rüstung aus Items: Malphite 150, Ornn 125 – Durchdringung lohnt sich."

      assert Enum.map(rec.champions, & &1.champion_id) == ["Malphite", "Ornn"]
    end

    test "magic-resistant tanks → Void Staff for a mage", ctx do
      snap =
        snapshot(me("Ahri"), [
          enemy("Malphite", items: [@spirit]),
          enemy("Ornn", items: [@spirit]),
          enemy("Ashe"),
          enemy("Garen")
        ])

      recs = recommend(ctx, snap)
      assert Enum.any?(recs, &(&1.item_id == @void and &1.need == :magic_pen))

      assert Enum.find(recs, &(&1.item_id == @void)).reason =~
               "Magieresistenz aus Items: Malphite 60, Ornn 60"
    end

    test "burst assassins and mages → Zhonya, a fed Zed is named", ctx do
      snap =
        snapshot(me("Ahri"), [
          enemy("Zed", kills: 8, deaths: 1, level: 14, items: [@bloodthirster]),
          enemy("Syndra"),
          enemy("Annie"),
          enemy("Ornn"),
          enemy("Ashe")
        ])

      assert [%Recommendation{item_id: @zhonya, need: :burst} = rec | _] = recommend(ctx, snap)
      assert rec.reason =~ "Überlebt den Burst von Zed"
      assert rec.reason =~ "(Zed ist 8/1)"
      assert hd(rec.champions).champion_id == "Zed"
    end

    test "lots of hard CC → tenacity or cleanse", ctx do
      snap =
        snapshot(me("Jinx"), [
          enemy("Leona"),
          enemy("Nautilus"),
          enemy("Lux"),
          enemy("Ashe"),
          enemy("Annie")
        ])

      recs = recommend(ctx, snap)
      cc = Enum.find(recs, &(&1.need == :crowd_control))
      assert cc.item_id in [@mercurial, @treads]
      assert cc.reason =~ "Viel harte Kontrolle von"
    end

    test "owned items, mismatched classes and boots after boots are excluded", ctx do
      enemies = [enemy("Zed", kills: 8, deaths: 1), enemy("Syndra"), enemy("Soraka")]
      ids = recommend(ctx, snapshot(me("Ahri", [@zhonya, @sorc_shoes]), enemies)) |> ids()

      refute @zhonya in ids
      refute @mortal in ids
      refute @dominik in ids
      refute @treads in ids
      refute @steelcaps in ids
      assert ids != []
    end

    test "at most three, one per main need, best first; nothing without needs", ctx do
      snap =
        snapshot(me("Jinx"), [
          enemy("Soraka"),
          enemy("Malphite", items: [@randuin, @thornmail]),
          enemy("Leona"),
          enemy("Zed"),
          enemy("Ornn", items: [@sunfire])
        ])

      recs = recommend(ctx, snap)
      assert length(recs) <= 3

      mortal = Enum.find(recs, &(&1.item_id == @mortal))
      assert mortal.need == :armor_pen
      assert :anti_heal in mortal.also
      assert mortal.reason =~ "Durchdringung lohnt sich. Dazu schwere Wunden gegen Soraka."
      assert "Soraka" in Enum.map(mortal.champions, & &1.champion_id)

      assert recs |> Enum.map(& &1.need) |> Enum.uniq() |> length() == length(recs)
      assert Enum.sort_by(recs, &(-&1.score)) == recs

      assert recommend(ctx, snapshot(me("Jinx"), [])) == []
    end

    test "meta items of the own champion get a bonus", ctx do
      snap = snapshot(me("Ahri"), [enemy("Malphite", items: [@spirit]), enemy("Ornn")])
      base = recommend(ctx, snap) |> Enum.find(&(&1.item_id == @liandry))

      view = %BuildsView{
        champion: "Ahri",
        role: "MIDDLE",
        source: %Source{patches: ["16.24"], tiers: ~w(SILVER GOLD), games: 100, min_games: 30},
        rows: %{core: [%BuildRow{kind: :core, key: [@liandry, @rabadon, @void], games: 100}]}
      }

      boosted =
        recommend(ctx, snap, %{meta_builds: view}) |> Enum.find(&(&1.item_id == @liandry))

      assert base && boosted
      assert boosted.score > base.score
    end

    test "tiers: fed healers without anti-heal are a strong pick, weak needs optional", ctx do
      snap =
        snapshot(me("Jinx"), [
          enemy("Soraka", kills: 3, deaths: 1),
          enemy("Aatrox", kills: 11, deaths: 2, level: 14, items: [@bloodthirster]),
          enemy("Ornn"),
          enemy("Zed"),
          enemy("Ashe")
        ])

      assert [mortal, randuin] = recommend(ctx, snap)
      assert %Recommendation{item_id: @mortal, tier: :strong, need_value: 1.0} = mortal
      # Rüstungsbedarf vorhanden, aber nur mäßig gedeckt → knapp über der Schwelle
      assert %Recommendation{item_id: @randuin, tier: :optional} = randuin
      assert randuin.score < 0.55

      # klarer Kontroll-Bedarf, aber nur ein mittelstarkes Gegenmittel → Empfohlen
      cc =
        snapshot(me("Jinx"), [
          enemy("Leona"),
          enemy("Nautilus"),
          enemy("Lux"),
          enemy("Ashe"),
          enemy("Annie")
        ])

      assert %Recommendation{tier: :recommended} =
               recommend(ctx, cc) |> Enum.find(&(&1.need == :crowd_control))
    end

    test "tier/2 thresholds" do
      assert Situational.tier(1.0, 0.75) == :strong
      assert Situational.tier(1.4, 0.74) == :recommended
      assert Situational.tier(0.99, 1.0) == :recommended
      assert Situational.tier(0.55, 0.2) == :recommended
      assert Situational.tier(0.549, 1.0) == :optional
      assert Situational.tier(0.3, 0.3) == :optional
    end

    test "affordability: remaining cost and complete_now?", ctx do
      snap = snapshot(me("Jinx"), [enemy("Soraka"), enemy("Aatrox")], gold: 3100)

      assert [%Recommendation{item_id: @mortal, cost: 3000, complete_now?: true} | _] =
               recommend(ctx, snap)
    end
  end

  defp ids(recs), do: Enum.map(recs, & &1.item_id)
end
