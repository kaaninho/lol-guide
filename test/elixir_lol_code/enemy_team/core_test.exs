defmodule ElixirLolCode.EnemyTeam.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.EnemyTeam.{Core, DamageProfile, Enemy, Live, Report, TeamDamage, Threat}
  alias ElixirLolCode.LiveClient.{Player, Snapshot}
  alias ElixirLolCode.Meta.DamageShare

  # Kleine Kataloge wie aus StaticData (nur die genutzten Felder).
  @champions %{
    "Zed" => %{name: "Zed", tags: ["Assassin"], attack: 9, magic: 1},
    "Talon" => %{name: "Talon", tags: ["Assassin"], attack: 9, magic: 1},
    "Ahri" => %{name: "Ahri", tags: ["Mage", "Assassin"], attack: 3, magic: 8},
    "Lux" => %{name: "Lux", tags: ["Mage", "Support"], attack: 2, magic: 9},
    "Chogath" => %{name: "Cho'Gath", tags: ["Tank", "Mage"], attack: 3, magic: 7},
    "Malphite" => %{name: "Malphite", tags: ["Tank", "Fighter"], attack: 5, magic: 7},
    "Garen" => %{name: "Garen", tags: ["Fighter", "Tank"], attack: 7, magic: 1},
    "Soraka" => %{name: "Soraka", tags: ["Support", "Mage"], attack: 2, magic: 7},
    "Jinx" => %{name: "Jinx", tags: ["Marksman"], attack: 9, magic: 4},
    "MonkeyKing" => %{name: "Wukong", tags: ["Fighter", "Tank"], attack: 8, magic: 2},
    "Draven" => %{name: "Draven", tags: ["Marksman"], attack: 9, magic: 1},
    "Blank" => %{name: "Blank", tags: [], attack: 0, magic: 0}
  }

  @items %{
    3072 => %{name: "Blutdürster", gold: 3400, tags: ["Damage", "LifeSteal"]},
    3142 => %{name: "Youmuus Geistklinge", gold: 2800, tags: ["Damage"]},
    6692 => %{name: "Finsternis", gold: 3000, tags: ["Damage"]},
    1036 => %{name: "Langschwert", gold: 350, tags: ["Damage"]},
    3340 => %{name: "Totem", gold: 0, tags: ["Trinket"]},
    4633 => %{name: "Riftmaker", gold: 3100, tags: ["SpellDamage", "SpellVamp"]}
  }

  defp sample(name, p, m, t),
    do: %{champion_name: name, physical: p, magic: m, true_damage: t}

  defp enemy(id, name \\ nil), do: %{champion_id: id, champion_name: name || id}

  defp player(id, opts) do
    struct!(
      %Player{team: :chaos, champion_id: id, champion_name: Keyword.get(opts, :name, id)},
      Keyword.delete(opts, :name)
    )
  end

  defp snapshot(enemies) do
    %Snapshot{
      active_riot_id: "Me#EUW",
      me: %Player{team: :order, champion_id: "Ahri", champion_name: "Ahri"},
      game_time: 1200.0,
      enemies: enemies
    }
  end

  defp profiles(champion_shares, games \\ 5) do
    champion_shares
    |> Enum.flat_map(fn {name, {p, m, t}} ->
      for _ <- 1..games, do: sample(name, p, m, t)
    end)
    |> Core.damage_profiles()
  end

  defp physical_team(snapshot) do
    Core.analyze(%{
      enemies: [enemy("Zed"), enemy("Talon"), enemy("Jinx"), enemy("Garen"), enemy("Lux")],
      profiles:
        profiles(%{
          "Zed" => {90, 5, 5},
          "Talon" => {88, 4, 8},
          "Jinx" => {95, 5, 0},
          "Garen" => {60, 0, 40},
          "Lux" => {5, 95, 0}
        }),
      champions: @champions,
      items: @items,
      snapshot: snapshot
    })
  end

  describe "damage_profiles/1" do
    test "averages the per-game shares, every game counts equally" do
      profiles =
        Core.damage_profiles([
          sample("Zed", 9000, 1000, 0),
          # viel mehr Schaden, zählt trotzdem nur als ein Spiel
          sample("Zed", 35_000, 0, 5000)
        ])

      assert %DamageProfile{champion_id: "Zed", games: 2, source: :matches} = p = profiles["zed"]
      assert_in_delta p.physical, (0.9 + 0.875) / 2, 1.0e-9
      assert_in_delta p.magic, 0.05, 1.0e-9
      assert_in_delta p.true_damage, 0.0625, 1.0e-9
    end

    test "keys are case-insensitive champion names (match-v5 vs. Data Dragon)" do
      profiles = Core.damage_profiles([sample("FiddleSticks", 0, 100, 0)])
      assert Map.keys(profiles) == ["fiddlesticks"]

      profile = Core.damage_profile("Fiddlesticks", profiles, %{}, 1)
      assert %DamageProfile{champion_id: "Fiddlesticks", magic: 1.0, source: :matches} = profile
    end

    test "ignores unusable samples" do
      assert Core.damage_profiles([
               sample(nil, 1, 1, 1),
               sample("", 1, 1, 1),
               sample("Zed", nil, 100, 0),
               sample("Zed", -1, 100, 0),
               sample("Zed", 0, 0, 0),
               %{champion_name: "Zed"}
             ]) == %{}
    end
  end

  describe "damage_profile/4" do
    test "uses real data from min_games on, otherwise estimates from Data Dragon" do
      profiles = profiles(%{"Ahri" => {200, 700, 100}}, 4)

      assert %DamageProfile{source: :ddragon, games: 4} =
               estimate = Core.damage_profile("Ahri", profiles, @champions, 5)

      assert_in_delta estimate.physical, 3 / 11, 1.0e-9
      assert_in_delta estimate.magic, 8 / 11, 1.0e-9
      assert estimate.true_damage == 0.0

      assert %DamageProfile{source: :matches, games: 4, physical: 0.2} =
               Core.damage_profile("Ahri", profiles, @champions, 4)
    end

    test "unknown without data, without champion id or without a rating" do
      assert %DamageProfile{source: :unknown, games: 0} =
               Core.damage_profile("Locke", %{}, @champions)

      assert %DamageProfile{source: :unknown} = Core.damage_profile(nil, %{}, @champions)
      assert %DamageProfile{source: :unknown} = Core.damage_profile("Blank", %{}, @champions)
      assert Core.min_games() == 5
    end
  end

  describe "damage_kind/1 and team_damage/1" do
    test "main damage from 60 % on" do
      assert Core.damage_kind(%DamageProfile{physical: 0.6, magic: 0.4, source: :matches}) ==
               :physical

      assert Core.damage_kind(%DamageProfile{physical: 0.3, magic: 0.6, source: :ddragon}) ==
               :magic

      assert Core.damage_kind(%DamageProfile{physical: 0.5, magic: 0.4, source: :matches}) ==
               :mixed

      assert Core.damage_kind(%DamageProfile{}) == nil
    end

    test "unweighted average of the known profiles" do
      team =
        Core.team_damage([
          %DamageProfile{physical: 1.0, source: :matches},
          %DamageProfile{magic: 0.5, physical: 0.3, true_damage: 0.2, source: :ddragon},
          %DamageProfile{}
        ])

      assert %TeamDamage{known: 2, from_matches: 1, from_ddragon: 1} = team
      assert_in_delta team.physical, 0.65, 1.0e-9
      assert_in_delta team.magic, 0.25, 1.0e-9
      assert_in_delta team.true_damage, 0.1, 1.0e-9

      assert Core.team_damage([%DamageProfile{}]) == %TeamDamage{}
    end
  end

  describe "live_stats/2 and strength/2" do
    test "strength = item gold + level, kills, assists, deaths" do
      p =
        player("Zed", items: [3142, 1036, 3340, 9999], level: 10, kills: 4, deaths: 2, assists: 3)

      assert Core.item_gold(p.items, @items) == 3150
      # 3150 + 2000 + 600 + 150 - 300
      assert Core.strength(p, @items) == 5600
      assert Core.strength(player("Zed", deaths: 10), @items) == 0
    end

    test "fed and behind relative to the enemy average" do
      lives =
        Core.live_stats(
          [
            player("Zed", items: [3142, 6692, 1036], level: 13, kills: 9, deaths: 1),
            player("Lux", level: 9, deaths: 4, assists: 2),
            player("Jinx", items: [6692, 1036], level: 11, kills: 3, deaths: 2),
            nil,
            player("Garen", items: [3142], level: 11, kills: 2, deaths: 2, assists: 2)
          ],
          @items
        )

      assert [
               %Live{status: :fed} = zed,
               %Live{status: :behind},
               %Live{status: :even},
               nil,
               %Live{status: :even}
             ] = lives

      assert zed.item_gold == 6150
      assert zed.strength == 6150 + 2600 + 1350 - 150
      # Ø = (9950 + 1300 + 5700 + 5100) / 4
      assert zed.relative == 80
    end

    test "small gaps early in the game are no fed/behind" do
      lives =
        Core.live_stats(
          [
            player("Zed", level: 3, kills: 1),
            player("Lux", level: 2),
            player("Jinx", level: 2, deaths: 1)
          ],
          @items
        )

      assert Enum.all?(lives, &(&1.status == :even))
    end

    test "no status with fewer than three enemies with live data" do
      assert [%Live{status: nil, relative: nil}, %Live{status: nil}, nil] =
               Core.live_stats(
                 [player("Zed", items: [3142, 6692], level: 13), player("Lux", level: 5), nil],
                 @items
               )
    end
  end

  describe "analyze/2 threats" do
    test "spectator data only: kit healers, hard CC, frontline, assassins, stealth" do
      report =
        Core.analyze(%{
          enemies: [
            enemy("Zed"),
            enemy("Soraka"),
            enemy("Chogath", "Cho'Gath"),
            enemy("Malphite"),
            enemy("MonkeyKing", "Wukong")
          ],
          champions: @champions
        })

      assert %Report{live?: false, game_time: nil, meta: nil} = report

      assert Enum.map(report.threats, & &1.kind) == [
               :healing,
               :stealth,
               :hard_cc,
               :assassins,
               :frontline
             ]

      by_kind = Map.new(report.threats, &{&1.kind, &1})

      assert %Threat{detail: "Soraka (Heilung im Kit)", champions: ["Soraka"]} = by_kind.healing
      assert by_kind.stealth.champions == ["Wukong"]
      assert by_kind.hard_cc.champions == ["Cho'Gath", "Malphite"]
      assert by_kind.hard_cc.detail == "Cho'Gath und Malphite"
      assert by_kind.assassins.champions == ["Zed"]
      # Wukong hat "Tank" nur als Nebentag
      assert by_kind.frontline.champions == ["Cho'Gath", "Malphite"]

      assert [%Enemy{champion_name: "Zed", threats: [:assassins]} | _] = report.enemies
      assert Enum.at(report.enemies, 1).threats == [:healing]
    end

    test "thresholds: one CC champion or one tank is no threat, Ahri is no assassin" do
      report =
        Core.analyze(%{
          enemies: [enemy("Ahri"), enemy("Chogath"), enemy("Jinx"), enemy("Garen")],
          champions: @champions
        })

      assert report.threats == []
      assert Enum.all?(report.enemies, &(&1.threats == []))
    end

    test "lifesteal items count from two enemies on (live data only)" do
      enemies = [enemy("Zed"), enemy("Jinx"), enemy("Draven"), enemy("Lux")]

      one =
        Core.analyze(%{
          enemies: enemies,
          champions: @champions,
          items: @items,
          snapshot: snapshot([player("Jinx", items: [3072])])
        })

      refute Enum.any?(one.threats, &(&1.kind == :healing))

      two =
        Core.analyze(%{
          enemies: enemies,
          champions: @champions,
          items: @items,
          snapshot: snapshot([player("Jinx", items: [3072]), player("Lux", items: [4633])])
        })

      assert %Threat{detail: "Jinx und Lux (Lebensraub-Items)"} =
               Enum.find(two.threats, &(&1.kind == :healing))
    end
  end

  describe "with_meta/2" do
    test "meta profiles with enough games replace the own ones" do
      own = profiles(%{"Zed" => {90, 5, 5}, "Lux" => {0, 100, 0}})

      meta = %{
        "zed" => %DamageShare{
          champion: "Zed",
          physical: 0.7,
          magic: 0.1,
          true_damage: 0.2,
          games: 400,
          patches: ["16.24"]
        },
        "lux" => %DamageShare{
          champion: "Lux",
          physical: 0.5,
          magic: 0.5,
          games: 29,
          patches: ["16.24"]
        },
        "ahri" => %DamageShare{
          champion: "Ahri",
          magic: 1.0,
          games: 30,
          patches: ["16.24", "16.23"]
        }
      }

      merged = Core.with_meta(own, meta)

      assert %DamageProfile{source: :meta, games: 400, physical: 0.7, patches: ["16.24"]} =
               merged["zed"]

      assert %DamageProfile{source: :matches, magic: 1.0} = merged["lux"]
      assert %DamageProfile{source: :meta, champion_id: "Ahri"} = merged["ahri"]
      assert Core.with_meta(own, %{}) == own
    end

    test "the report names meta sources and their patches" do
      profiles =
        Core.with_meta(profiles(%{"Talon" => {85, 10, 5}}), %{
          "zed" => %DamageShare{
            champion: "Zed",
            physical: 0.9,
            magic: 0.1,
            games: 400,
            patches: ["16.24"]
          },
          "ahri" => %DamageShare{
            champion: "Ahri",
            magic: 1.0,
            games: 60,
            patches: ["16.23", "16.24"]
          }
        })

      report =
        Core.analyze(%{
          enemies: [enemy("Zed"), enemy("Talon"), enemy("Ahri"), enemy("Lux")],
          profiles: profiles,
          champions: @champions
        })

      assert %TeamDamage{known: 4, from_meta: 2, from_matches: 1, from_ddragon: 1} = report.damage
      assert report.meta == %{patches: ["16.24", "16.23"], enemies: 2}
      assert Core.analyze(%{enemies: [enemy("Lux")], champions: @champions}).meta == nil
    end
  end

  describe "analyze/2 damage and live data" do
    test "real profiles beat the Data Dragon estimate, unknown champions are left out" do
      profiles = profiles(%{"Zed" => {90, 5, 5}, "Talon" => {85, 10, 5}})

      report =
        Core.analyze(%{
          enemies: [enemy("Zed"), enemy("Talon"), enemy("Lux"), enemy("Locke")],
          profiles: profiles,
          champions: @champions
        })

      assert %TeamDamage{known: 3, from_matches: 2, from_ddragon: 1} = report.damage
      assert_in_delta report.damage.physical, (0.9 + 0.85 + 2 / 11) / 3, 1.0e-9

      assert [%{damage: %{source: :matches}}, _, %{damage: %{source: :ddragon}}, unknown] =
               report.enemies

      assert unknown.damage.source == :unknown
      assert report.min_games == 5
    end

    test "matches live players by champion id, otherwise by name" do
      report =
        Core.analyze(%{
          enemies: [enemy("MonkeyKing", "Wukong"), enemy(nil, "Naafiri"), enemy("Lux")],
          champions: @champions,
          items: @items,
          snapshot:
            snapshot([
              player("MonkeyKing", name: "Wukong", level: 9),
              player(nil, name: "naafiri", level: 8),
              player("Zed", level: 7)
            ])
        })

      assert report.live?
      assert report.game_time == 1200.0
      assert [%{live: %Live{level: 9}}, %{live: %Live{level: 8}}, %{live: nil}] = report.enemies
    end

    test "a snapshot without me (spectator on this PC) is ignored" do
      report =
        Core.analyze(%{
          enemies: [enemy("Zed")],
          snapshot: %Snapshot{me: nil, enemies: [player("Zed", level: 5)]}
        })

      refute report.live?
      assert [%{live: nil}] = report.enemies
    end
  end

  describe "tips" do
    test "physical team with fed assassins (example from the brief)" do
      fed = [3142, 6692, 1036]

      report =
        physical_team(
          snapshot([
            player("Zed", items: fed, level: 13, kills: 8, deaths: 1),
            player("Talon", items: fed, level: 13, kills: 7, deaths: 2),
            player("Jinx", level: 9, deaths: 4),
            player("Garen", level: 9, deaths: 3),
            player("Lux", level: 8, deaths: 5)
          ])
        )

      assert [damage_tip | rest] = report.tips
      assert length(report.tips) == 3

      assert damage_tip ==
               "68 % körperlicher Schaden, Zed und Talon gefüttert → Rüstung früh einplanen."

      # Zed und Talon schon im Schadens-Hinweis → kein eigener „gefüttert“-Hinweis
      refute Enum.any?(rest, &(&1 =~ "gefüttert"))
      assert hd(rest) =~ "Unsichtbarkeit (Talon) → Kontrollwards"
    end

    test "strong share adds that the other resistance hardly pays off" do
      report =
        Core.analyze(%{
          enemies: [enemy("Zed"), enemy("Talon"), enemy("Jinx")],
          profiles: profiles(%{"Zed" => {90, 5, 5}, "Talon" => {88, 4, 8}, "Jinx" => {95, 5, 0}}),
          champions: @champions
        })

      assert hd(report.tips) ==
               "91 % körperlicher Schaden → Rüstung früh einplanen; reine Magieresistenz lohnt hier kaum."
    end

    test "magic and mixed teams" do
      magic =
        Core.analyze(%{
          enemies: [enemy("Lux"), enemy("Ahri"), enemy("Soraka")],
          champions: @champions
        })

      assert hd(magic.tips) =~ "magischer Schaden → Magieresistenz früh einplanen"

      mixed =
        Core.analyze(%{
          enemies: [enemy("Lux"), enemy("Jinx"), enemy("Garen"), enemy("Ahri")],
          champions: @champions
        })

      assert hd(mixed.tips) =~ "Gemischter Schaden ("
    end

    test "fed enemy of another damage type gets an own tip" do
      report =
        physical_team(
          snapshot([
            player("Zed", level: 9, deaths: 3),
            player("Talon", level: 9, deaths: 3),
            player("Jinx", level: 9, deaths: 3),
            player("Garen", level: 9, deaths: 3),
            player("Lux", items: [3142, 6692, 1036], level: 14, kills: 9)
          ])
        )

      assert Enum.at(report.tips, 1) ==
               "Lux ist gefüttert → nicht allein kämpfen, auf das Team warten."
    end

    test "no damage tip with fewer than three known enemies; at most three tips" do
      assert Core.analyze(%{enemies: [enemy("Zed"), enemy("Talon")], champions: @champions}).tips ==
               [
                 "Unsichtbarkeit (Talon) → Kontrollwards und Sweeper (Orakel-Linse) mitnehmen.",
                 "Assassinen (Zed und Talon) → Nicht allein an der Seite stehen; defensive Items (Stundenglas, Schutzengel) früher."
               ]

      assert Core.tips(%TeamDamage{}, [], []) == []
    end
  end
end
