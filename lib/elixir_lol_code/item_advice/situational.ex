defmodule ElixirLolCode.ItemAdvice.Situational do
  @moduledoc """
  Functional Core für situative Item-Empfehlungen („Baue jetzt X – das wirkt am stärksten
  gegen A und B, weil …“). Nur reine Funktionen; Snapshot (Live Client), Item- und
  Champion-Katalog (Data Dragon), Schadensprofile und Meta-Builds kommen als Argument.
  Keine Riot-Anfragen, alles aus dem, was im Spiel per Tab sichtbar ist.

  ## 1. Bedrohungsprofil (`threats/2`)

  Je Gegner (`EnemyThreat`): Schadensart (`ItemAdvice.Core.enemy_damage_kind/3`: echtes
  Schadensprofil, sonst Data Dragon), Klassen (Data-Dragon-Tags), Heilung (`:kit` laut
  `ItemAdvice.Core.healing_champions/0`, `:items` bei Lebensraub/Omnivampir-Items),
  harte Kontrolle (`EnemyTeam.Core.hard_cc_champions/0`), Burst (Assassine = 1,0,
  Magier mit Haupttag „Mage“ und magischem Schaden = 0,7), Rüstung/MR/Leben aus seinen Items (`stats` aus `item.json`)
  und **Gefährlichkeit** `danger` = Stärke (`EnemyTeam.Core.strength/2`: Item-Gold,
  Level, K/D/A) geteilt durch den Ø aller Gegner, begrenzt auf
  #{0.5}–#{2.0} (ohne Live-Werte 1,0). Ein Gefütterter zählt also bis zu doppelt.

  Daraus die **Bedarfe** 0,0–1,0 (`ThreatProfile.needs`):

  | Bedarf | Formel |
  |---|---|
  | `:anti_heal` | Σ Heilung × danger / #{2.0} (Heilung: Kit 1,0, Items 0,5); halbiert, wenn ein Mitspieler schon Anti-Heilung hat; 0, wenn man selbst eine hat |
  | `:armor` / `:magic_resist` | danger-gewichteter Anteil körperlicher bzw. magischer Gegner (gemischt halb), erst ab #{0.6} und mindestens drei einschätzbaren Gegnern |
  | `:armor_pen` / `:magic_pen` | Σ (Rüstung bzw. MR aus Items / #{80} + 0,3 für Tanks) × danger / #{2.0} |
  | `:anti_tank` | Σ (Leben aus Items / #{800} + 0,5 für Tanks) × danger / #{2.0} |
  | `:crowd_control` | Σ danger der Gegner mit viel harter Kontrolle / #{3.0} |
  | `:burst` | Σ Burst × danger / #{2.5} |

  ## 2. Item-Wirkungen (`effects/2`)

  Aus Data Dragon: `:armor` (Rüstung / #{60}, ohne Wert 0,6 bei Tag `Armor`),
  `:magic_resist` (analog `SpellBlock`), `:health` (Leben / #{400}), `:tenacity`
  (Tag `Tenacity`), schwache Durchdringung (Tags `ArmorPenetration`/`MagicPenetration`
  = 0,3 – meist Letalität bzw. flache Durchdringung). Gepflegt (`curated_effects/0`):
  Anti-Heilung, Stasis, Zauberschild, Reinigen, Prozent-Durchdringung, Prozent-Leben-
  Schaden, Schilde und zwei Stiefel (Merkurs Schuhe, Stahlkappen).

  ## 3. Bewertung (`recommend/2`)

  `score = Σ_Bedarf Bedarf × Gewicht(Bedarf) × Σ_Wirkung Stärke × Passung(Bedarf, Wirkung)`
  × Klassen-Passung, dann `+ #{0.2} × Meta-Anteil` (Anteil der Meta-Kernpfade/erste
  Items des eigenen Champions mit dem Item) `+ #{0.1}`, wenn man das Item schon selbst
  gebaut hat, `+ #{0.1} × Kauffortschritt` (1,0 = jetzt komplett bezahlbar, sonst
  Anteil der schon bezahlten Komponenten). Gewichte in `need_weights/0`, Passung in
  `@matches`.

  Kandidaten: fertige Items (`finished`) plus die gepflegten Stiefel, solange man keine
  aufgewerteten Stiefel hat; ohne schon gekaufte Items. Klassen-Passung des eigenen
  Champions (`ItemAdvice.Core.champion_class/1`): AP-Champion nur AP- oder reine
  Verteidigungs-Items (× #{0.6}), AD-Champion analog, Tank nur Verteidigung (× 1,0)
  bzw. Schadens-Items mit Verteidigungswerten (× 0,8). Items aus den Meta-Builds des
  Champions sind immer erlaubt (× 1,0). Gezeigt werden höchstens #{3} Items mit
  Score ≥ #{0.3}, je Haupt-Bedarf nur eines.

  **Stufe** (`tier/2`, `Recommendation.tier`) aus dem End-Score und der Stärke des
  Haupt-Bedarfs (`need_value`):

  | Stufe | Bedingung | Anzeige |
  |---|---|---|
  | `:strong` | Score ≥ #{1.0} und Haupt-Bedarf ≥ #{0.75} | „Sehr stark empfohlen“ |
  | `:recommended` | Score ≥ #{0.55} | „Empfohlen“ |
  | `:optional` | sonst (Score ≥ #{0.3}) | „Kann man machen“ |

  Diese Stufe ist die rohe Einschätzung. `ItemAdvice.Decision` deckelt sie danach: vor dem
  2. Kern-Item ist eine Defensiv-/Antwort-Empfehlung höchstens `:recommended`, außer bei
  akuter Lage (gefütterte Quelle der Bedrohung, viele eigene Tode).

  ## 4. Begründung

  Konkret und deutsch, mit den betroffenen Champions (gefütterte mit K/D/A), z. B.
  „Schwere Wunden gegen Soraka und Aatrox (Heilung im Kit, zusammen 14 Kills)“.
  """

  alias ElixirLolCode.EnemyTeam.Core, as: EnemyTeamCore
  alias ElixirLolCode.ItemAdvice.Core
  alias ElixirLolCode.ItemAdvice.{EnemyThreat, Recommendation, ThreatProfile}
  alias ElixirLolCode.LiveClient.{Player, Snapshot}
  alias ElixirLolCode.Meta.{BuildRow, BuildsView}

  @min_danger 0.5
  @max_danger 2.0
  @heal_scale 2.0
  @heal_items_factor 0.5
  @damage_min_share 0.6
  @armor_ref 80
  @tank_bonus 0.3
  @health_ref 800
  @tank_health_bonus 0.5
  @tank_scale 2.0
  @cc_scale 3.0
  @burst_scale 2.5
  @assassin_burst 1.0
  @mage_burst 0.7

  @armor_stat_ref 60
  @health_stat_ref 400
  @weak_pen 0.3

  @meta_bonus 0.2
  @familiar_bonus 0.1
  @afford_bonus 0.1
  @defensive_fit 0.6
  @tank_damage_fit 0.8
  @min_score 0.3
  @max_recommendations 3
  @fed_danger 1.25
  @min_stat 30
  @min_secondary 0.2

  # Stufen (`tier/2`), kalibriert an den Test-Szenarien: gefütterte Heiler ohne eigene
  # Anti-Heilung ≈ Score 1,1 bei Bedarf 1,0 → `:strong`; ein einzelner klarer, aber
  # schwächer gedeckter Bedarf (z. B. Kontrolle über Merkurs Krummsäbel) ≈ 0,55–0,85 →
  # `:recommended`; knapp über `@min_score` → `:optional`.
  @strong_score 1.0
  @strong_need 0.75
  @recommended_score 0.55

  @need_weights %{
    anti_heal: 1.0,
    armor: 0.8,
    magic_resist: 0.8,
    armor_pen: 0.9,
    magic_pen: 0.9,
    anti_tank: 0.7,
    crowd_control: 0.7,
    burst: 0.9
  }

  # Bedarf → Wirkung → Passung.
  @matches %{
    anti_heal: %{anti_heal: 1.0},
    armor: %{armor: 1.0, health: 0.3},
    magic_resist: %{magic_resist: 1.0, health: 0.3},
    armor_pen: %{armor_pen: 1.0},
    magic_pen: %{magic_pen: 1.0},
    anti_tank: %{anti_tank: 1.0, armor_pen: 0.3, magic_pen: 0.3},
    crowd_control: %{tenacity: 1.0, cleanse: 0.8, spell_shield: 0.5},
    burst: %{stasis: 1.0, spell_shield: 0.7, shield: 0.7}
  }

  # Schlüsseleffekte, die man aus Tags nicht sicher erkennt (Item-IDs, Stärke 0–1).
  @curated_effects %{
    # Schwere Wunden
    3033 => %{anti_heal: 1.0, armor_pen: 0.8},
    3075 => %{anti_heal: 1.0},
    3165 => %{anti_heal: 1.0},
    6609 => %{anti_heal: 1.0},
    3123 => %{anti_heal: 0.6},
    3076 => %{anti_heal: 0.6},
    3916 => %{anti_heal: 0.6},
    3011 => %{anti_heal: 0.8},
    # Stasis / Wiederbelebung
    3157 => %{stasis: 1.0},
    3026 => %{stasis: 0.6},
    # Zauberschild
    3102 => %{spell_shield: 1.0},
    3814 => %{spell_shield: 1.0},
    # Reinigen
    3139 => %{cleanse: 1.0},
    3140 => %{cleanse: 1.0},
    # Prozent-Durchdringung
    3036 => %{armor_pen: 1.0},
    6694 => %{armor_pen: 0.8},
    3071 => %{armor_pen: 0.7, anti_tank: 0.3},
    3135 => %{magic_pen: 1.0},
    3137 => %{magic_pen: 0.8},
    # Prozent-Leben-Schaden
    3153 => %{anti_tank: 1.0},
    6653 => %{anti_tank: 1.0},
    # Schilde / Schaden abfedern
    3156 => %{shield: 1.0},
    3053 => %{shield: 0.8},
    6673 => %{shield: 0.8},
    3742 => %{shield: 0.7},
    # Stiefel
    3111 => %{tenacity: 0.8, magic_resist: 0.4},
    3047 => %{armor: 0.5}
  }

  @boots [3111, 3047]

  @need_order [
    :anti_heal,
    :burst,
    :armor_pen,
    :magic_pen,
    :anti_tank,
    :armor,
    :magic_resist,
    :crowd_control
  ]

  @ap_tags ["SpellDamage", "MagicPenetration"]
  @ad_tags ["Damage", "CriticalStrike", "AttackSpeed", "ArmorPenetration", "LifeSteal"]
  @defense_tags ["Armor", "SpellBlock", "Health"]

  @type input :: %{
          required(:snapshot) => Snapshot.t(),
          required(:items) => map(),
          required(:champions) => map(),
          optional(:damage_profiles) => EnemyTeamCore.profiles(),
          optional(:meta_builds) => BuildsView.t() | nil,
          optional(:own_items) => [pos_integer()]
        }

  @doc "Gewichte der Bedarfe in der Bewertung."
  @spec need_weights() :: %{atom() => float()}
  def need_weights, do: @need_weights

  @doc "Gepflegte Schlüsseleffekte je Item-ID (siehe Moduldoku)."
  @spec curated_effects() :: %{pos_integer() => %{atom() => float()}}
  def curated_effects, do: @curated_effects

  # ---------------------------------------------------------------------------
  # 1. Bedrohungsprofil
  # ---------------------------------------------------------------------------

  @doc """
  Bedrohungsprofil des Gegnerteams aus Sicht von `snapshot.me`. Ohne `me` → leeres Profil.
  """
  @spec threats(Snapshot.t(), map()) :: ThreatProfile.t()
  def threats(snapshot, catalogs)

  def threats(%Snapshot{me: %Player{} = me} = snapshot, catalogs) do
    items = Map.fetch!(catalogs, :items)
    champions = Map.get(catalogs, :champions, %{})
    profiles = Map.get(catalogs, :damage_profiles, %{})

    enemies =
      snapshot.enemies
      |> Enum.reject(&is_nil(&1.champion_id))
      |> Enum.map(&enemy(&1, items, champions, profiles))
      |> with_danger()

    ally_items = Enum.flat_map(snapshot.allies, & &1.items)

    %ThreatProfile{
      enemies: enemies,
      needs: needs(enemies, owns_anti_heal?(me.items), owns_anti_heal?(ally_items))
    }
  end

  def threats(_snapshot, _catalogs), do: %ThreatProfile{}

  defp enemy(%Player{} = player, items, champions, profiles) do
    profile = Map.get(champions, player.champion_id, %{})
    tags = Map.get(profile, :tags, [])
    damage = Core.enemy_damage_kind(player, champions, profiles)

    healing =
      cond do
        player.champion_id in Core.healing_champions() -> :kit
        Enum.any?(player.items, &Core.heal_item?(items, &1)) -> :items
        true -> nil
      end

    burst =
      cond do
        "Assassin" in tags -> @assassin_burst
        List.first(tags) == "Mage" and damage == :ap -> @mage_burst
        true -> 0.0
      end

    %EnemyThreat{
      champion_id: player.champion_id,
      champion_name: player.champion_name || Map.get(profile, :name) || player.champion_id,
      damage: damage,
      classes: tags,
      tank?: List.first(tags) == "Tank",
      healing: healing,
      hard_cc?: player.champion_id in EnemyTeamCore.hard_cc_champions(),
      burst: burst,
      armor: stat_sum(player.items, items, "FlatArmorMod"),
      magic_resist: stat_sum(player.items, items, "FlatSpellBlockMod"),
      health: stat_sum(player.items, items, "FlatHPPoolMod"),
      kills: player.kills,
      deaths: player.deaths,
      assists: player.assists,
      level: player.level,
      strength: EnemyTeamCore.strength(player, items)
    }
  end

  defp with_danger(enemies) do
    avg =
      case enemies do
        [] -> 0
        list -> Enum.sum_by(list, & &1.strength) / length(list)
      end

    Enum.map(enemies, fn enemy ->
      danger =
        if avg > 0,
          do: (enemy.strength / avg) |> max(@min_danger) |> min(@max_danger),
          else: 1.0

      %{enemy | danger: Float.round(danger * 1.0, 2)}
    end)
  end

  defp stat_sum(item_ids, items, key) do
    item_ids
    |> Enum.sum_by(fn id ->
      items |> Map.get(id, %{}) |> Map.get(:stats, %{}) |> Map.get(key, 0)
    end)
    |> round()
  end

  defp needs(enemies, own_anti_heal?, ally_anti_heal?) do
    heal =
      cond do
        own_anti_heal? -> 0.0
        ally_anti_heal? -> 0.5
        true -> 1.0
      end

    %{
      anti_heal: heal * scaled(enemies, &heal_value/1, @heal_scale),
      armor: damage_share(enemies, :ad),
      magic_resist: damage_share(enemies, :ap),
      armor_pen: scaled(enemies, &(&1.armor / @armor_ref + tank(&1, @tank_bonus)), @tank_scale),
      magic_pen:
        scaled(enemies, &(&1.magic_resist / @armor_ref + tank(&1, @tank_bonus)), @tank_scale),
      anti_tank:
        scaled(enemies, &(&1.health / @health_ref + tank(&1, @tank_health_bonus)), @tank_scale),
      crowd_control: scaled(enemies, &if(&1.hard_cc?, do: 1.0, else: 0.0), @cc_scale),
      burst: scaled(enemies, & &1.burst, @burst_scale)
    }
    |> Map.new(fn {need, value} -> {need, Float.round(value * 1.0, 2)} end)
  end

  defp heal_value(%EnemyThreat{healing: :kit}), do: 1.0
  defp heal_value(%EnemyThreat{healing: :items}), do: @heal_items_factor
  defp heal_value(_enemy), do: 0.0

  defp tank(%EnemyThreat{tank?: true}, bonus), do: bonus
  defp tank(_enemy, _bonus), do: 0.0

  defp scaled(enemies, value, scale) do
    min(1.0, Enum.sum_by(enemies, &(value.(&1) * &1.danger)) / scale)
  end

  defp damage_share(enemies, kind) do
    known = Enum.reject(enemies, &is_nil(&1.damage))
    total = Enum.sum_by(known, & &1.danger)

    share =
      if total > 0 do
        Enum.sum_by(known, fn e ->
          cond do
            e.damage == kind -> e.danger
            e.damage == :mixed -> e.danger / 2
            true -> 0.0
          end
        end) / total
      else
        0.0
      end

    if length(known) >= 3 and share >= @damage_min_share, do: share, else: 0.0
  end

  defp owns_anti_heal?(item_ids), do: Enum.any?(item_ids, &(&1 in Core.anti_heal_items()))

  # ---------------------------------------------------------------------------
  # 2. Item-Wirkungen
  # ---------------------------------------------------------------------------

  @doc "Wirkungen eines Items (`%{wirkung => stärke}`), siehe Moduldoku."
  @spec effects(pos_integer(), map()) :: %{atom() => float()}
  def effects(id, items) do
    item = Map.get(items, id, %{})
    tags = Map.get(item, :tags, [])
    stats = Map.get(item, :stats, %{})

    [
      armor: stat_effect(stats, "FlatArmorMod", "Armor" in tags, @armor_stat_ref),
      magic_resist:
        stat_effect(stats, "FlatSpellBlockMod", "SpellBlock" in tags, @armor_stat_ref),
      health: stat_effect(stats, "FlatHPPoolMod", "Health" in tags, @health_stat_ref),
      tenacity: if("Tenacity" in tags, do: 1.0, else: 0.0),
      armor_pen: if("ArmorPenetration" in tags, do: @weak_pen, else: 0.0),
      magic_pen: if("MagicPenetration" in tags, do: @weak_pen, else: 0.0)
    ]
    |> Enum.reject(fn {_effect, value} -> value == 0.0 end)
    |> Map.new()
    |> Map.merge(Map.get(@curated_effects, id, %{}), fn _k, a, b -> max(a, b) end)
  end

  defp stat_effect(stats, key, tagged?, ref) do
    case Map.get(stats, key) do
      value when is_number(value) and value > 0 -> min(1.0, value / ref)
      _ -> if tagged?, do: 0.6, else: 0.0
    end
  end

  # ---------------------------------------------------------------------------
  # 3. Bewertung
  # ---------------------------------------------------------------------------

  @doc """
  Bis zu #{@max_recommendations} situative Empfehlungen für `snapshot.me`, beste zuerst.
  `own_items` = Items aus eigenen Builds dieses Champions (kleiner Bonus).
  """
  @spec recommend(input(), keyword()) :: [Recommendation.t()]
  def recommend(input, opts \\ [])

  def recommend(%{snapshot: %Snapshot{me: %Player{} = me} = snapshot} = input, _opts) do
    items = input.items
    profile = threats(snapshot, input)

    if Enum.all?(profile.needs, fn {_need, value} -> value == 0.0 end) do
      []
    else
      class = Core.champion_class(Map.get(input.champions, me.champion_id))
      meta = meta_shares(Map.get(input, :meta_builds))
      familiar = MapSet.new(Map.get(input, :own_items, []))

      me
      |> candidates(items, meta)
      |> Enum.map(&score(&1, profile, items, class, meta, familiar))
      |> Enum.reject(&is_nil/1)
      |> Enum.sort_by(&{-&1.score, &1.item_id})
      |> Enum.take(@max_recommendations * 4)
      |> Enum.map(&with_purchase(&1, me, snapshot.current_gold, items))
      |> Enum.sort_by(&{-&1.score, &1.item_id})
      |> Enum.filter(&(&1.score >= @min_score))
      |> Enum.uniq_by(& &1.need)
      |> Enum.take(@max_recommendations)
      |> Enum.map(&%{with_reason(&1, profile) | tier: tier(&1.score, &1.need_value)})
    end
  end

  def recommend(_input, _opts), do: []

  @doc """
  Stufe einer Empfehlung aus End-Score und Stärke des Haupt-Bedarfs (0,0–1,0), siehe
  Moduldoku: `:strong` (Score ≥ #{@strong_score} und Bedarf ≥ #{@strong_need}),
  `:recommended` (Score ≥ #{@recommended_score}), sonst `:optional`.
  """
  @spec tier(number(), number()) :: Recommendation.tier()
  def tier(score, need_value) when score >= @strong_score and need_value >= @strong_need,
    do: :strong

  def tier(score, _need_value) when score >= @recommended_score, do: :recommended
  def tier(_score, _need_value), do: :optional

  defp candidates(me, items, meta) do
    owned = MapSet.new(me.items)
    has_boots? = Enum.any?(me.items, &upgraded_boots?(items, &1))

    for {id, item} <- items,
        not MapSet.member?(owned, id),
        Map.get(item, :finished) == true or (id in @boots and not has_boots?) or
          (Map.has_key?(meta, id) and Map.get(item, :gold, 0) >= 2000),
        do: id
  end

  defp upgraded_boots?(items, id) do
    case Map.get(items, id) do
      %{tags: tags, gold: gold} -> "Boots" in tags and gold > 300
      _ -> false
    end
  end

  defp score(id, profile, items, class, meta, familiar) do
    effects = effects(id, items)
    fit = if Map.has_key?(meta, id), do: 1.0, else: class_fit(class, Map.get(items, id, %{}))

    contributions =
      for {need, value} <- profile.needs,
          value > 0,
          match = Map.get(@matches, need, %{}),
          effect_value = Enum.sum_by(match, fn {e, m} -> Map.get(effects, e, 0.0) * m end),
          effect_value > 0,
          do: {need, value * Map.fetch!(@need_weights, need) * effect_value}

    if fit == 0.0 or contributions == [] do
      nil
    else
      [{need, _} | rest] =
        Enum.sort_by(contributions, fn {need, v} ->
          {-v, Enum.find_index(@need_order, &(&1 == need))}
        end)

      also = for {other, v} <- rest, v >= @min_secondary, do: other

      base = Enum.sum_by(contributions, &elem(&1, 1)) * fit

      bonus =
        @meta_bonus * Map.get(meta, id, 0.0) +
          if(MapSet.member?(familiar, id), do: @familiar_bonus, else: 0.0)

      item = Map.get(items, id, %{})

      %Recommendation{
        item_id: id,
        name: Map.get(item, :name, "Item #{id}"),
        gold: Map.get(item, :gold, 0),
        need: need,
        need_value: Map.fetch!(profile.needs, need),
        also: also,
        score: base + bonus
      }
    end
  end

  # Passung Item ↔ eigene Klasse (siehe Moduldoku); 0.0 = unpassend.
  defp class_fit(class, item) do
    tags = Map.get(item, :tags, [])
    stats = Map.get(item, :stats, %{})
    ap? = Enum.any?(tags, &(&1 in @ap_tags)) or Map.get(stats, "FlatMagicDamageMod", 0) > 0

    ad? =
      Enum.any?(tags, &(&1 in @ad_tags)) or Map.get(stats, "FlatPhysicalDamageMod", 0) > 0

    defense? = Enum.any?(tags, &(&1 in @defense_tags))

    case {class, ap?, ad?} do
      {:ap, true, _} -> 1.0
      {:ad, _, true} -> 1.0
      {:tank, false, false} -> if defense?, do: 1.0, else: 0.0
      {:tank, _, _} -> if defense?, do: @tank_damage_fit, else: 0.0
      {_class, false, false} -> if defense?, do: @defensive_fit, else: 0.0
      _mismatch -> 0.0
    end
  end

  # Anteil der Meta-Kernpfade (und ersten Items) mit diesem Item, 0.0–1.0.
  defp meta_shares(%BuildsView{rows: rows}) do
    for kind <- [:core, :first_item],
        list = Map.get(rows, kind, []),
        total = Enum.sum_by(list, & &1.games),
        total > 0,
        %BuildRow{key: key, games: games} <- list,
        id <- List.wrap(key),
        reduce: %{} do
      acc -> Map.update(acc, id, games / total, &min(1.0, &1 + games / total))
    end
  end

  defp meta_shares(_view), do: %{}

  defp with_purchase(rec, me, gold, items) do
    {cost, complete?, _purchases} = Core.purchase_plan(rec.item_id, me.items, gold, items)
    cost = cost || rec.gold

    progress =
      cond do
        complete? -> 1.0
        rec.gold > 0 -> max(0.0, 1 - cost / rec.gold)
        true -> 0.0
      end

    %{
      rec
      | cost: cost,
        complete_now?: complete?,
        score: Float.round(rec.score + @afford_bonus * progress, 3)
    }
  end

  # ---------------------------------------------------------------------------
  # 4. Begründung
  # ---------------------------------------------------------------------------

  defp with_reason(%Recommendation{need: need, also: also} = rec, profile) do
    {text, enemies} = reason(need, profile.enemies)

    {text, enemies} =
      case Enum.reject(also, &(family(&1) == family(need))) do
        [second | _] ->
          {extra, more} = short_reason(second, profile.enemies)
          {text <> " " <> extra, Enum.uniq_by(enemies ++ more, & &1.champion_id)}

        [] ->
          {text, enemies}
      end

    %{
      rec
      | reason: text,
        champions:
          Enum.map(enemies, &%{champion_id: &1.champion_id, champion_name: &1.champion_name})
    }
  end

  defp reason(:anti_heal, enemies) do
    targets = healers(enemies)
    kit? = Enum.any?(targets, &(&1.healing == :kit))
    vamps? = Enum.any?(targets, &(&1.healing == :items))
    kills = Enum.sum_by(targets, & &1.kills)

    details =
      [
        kit? && "Heilung im Kit",
        vamps? && "Lebensraub-Items",
        kills > 0 && "zusammen #{kills} #{plural(kills, "Kill", "Kills")}"
      ]
      |> Enum.filter(& &1)
      |> Enum.join(", ")

    {"Schwere Wunden gegen #{names(targets)} (#{details}).", targets}
  end

  defp reason(:burst, enemies) do
    targets = bursters(enemies)
    {"Überlebt den Burst von #{names(targets)}#{fed_suffix(targets)}.", targets}
  end

  defp reason(:armor_pen, enemies),
    do: stat_reason(enemies, :armor, "Rüstung", "Durchdringung lohnt sich")

  defp reason(:magic_pen, enemies),
    do: stat_reason(enemies, :magic_resist, "Magieresistenz", "Magiedurchdringung lohnt sich")

  defp reason(:anti_tank, enemies),
    do: stat_reason(enemies, :health, "Leben", "Prozent-Schaden wirkt am besten")

  defp reason(:armor, enemies), do: damage_reason(enemies, :ad, "körperlichen")
  defp reason(:magic_resist, enemies), do: damage_reason(enemies, :ap, "magischen")

  defp reason(:crowd_control, enemies) do
    targets = enemies |> Enum.filter(& &1.hard_cc?) |> by_danger()

    {"Viel harte Kontrolle von #{names(targets)} – Zähigkeit/Reinigen hält dich im Kampf.",
     targets}
  end

  # Durchdringung und Prozent-Schaden erklären sich gegenseitig – kein Zusatz.
  defp family(need) when need in [:armor_pen, :magic_pen, :anti_tank], do: :penetration
  defp family(need), do: need

  # Kurzer Zusatz für den zweitwichtigsten Bedarf desselben Items.
  defp short_reason(:anti_heal, enemies) do
    targets = healers(enemies)
    {"Dazu schwere Wunden gegen #{names(targets)}.", targets}
  end

  defp short_reason(:burst, enemies) do
    targets = bursters(enemies)
    {"Dazu Schutz vor dem Burst von #{names(targets)}.", targets}
  end

  defp short_reason(:crowd_control, enemies) do
    targets = enemies |> Enum.filter(& &1.hard_cc?) |> by_danger()
    {"Dazu weniger Kontrolle durch #{names(targets)}.", targets}
  end

  defp short_reason(:armor, enemies), do: short_damage(enemies, :ad, "Rüstung")
  defp short_reason(:magic_resist, enemies), do: short_damage(enemies, :ap, "Magieresistenz")

  defp short_reason(need, enemies) when need in [:armor_pen, :magic_pen, :anti_tank] do
    key = %{armor_pen: :armor, magic_pen: :magic_resist, anti_tank: :health}[need]
    targets = tank_targets(enemies, key)
    {"Dazu Durchschlagskraft gegen #{names(targets)}.", targets}
  end

  defp short_damage(enemies, kind, label) do
    targets = enemies |> Enum.filter(&(&1.damage == kind)) |> by_danger()
    {"Dazu #{label} gegen #{names(targets)}.", targets}
  end

  defp damage_reason(enemies, kind, label) do
    known = Enum.count(enemies, &(not is_nil(&1.damage)))
    targets = enemies |> Enum.filter(&(&1.damage == kind)) |> by_danger()

    {"#{length(targets)} von #{known} Gegnern machen vor allem #{label} Schaden: " <>
       "#{names(targets)}#{fed_suffix(targets)}#{strongest(targets)}.", targets}
  end

  # „Rüstung aus Items: Malphite 150, Ornn 125 – Durchdringung lohnt sich.“
  defp stat_reason(enemies, key, label, advice) do
    case tank_targets(enemies, key) do
      [] ->
        {"Das Gegnerteam ist robust – #{advice}.", []}

      targets ->
        if Enum.any?(targets, &(Map.fetch!(&1, key) >= @min_stat)) do
          values = Enum.map_join(targets, ", ", &"#{&1.champion_name} #{Map.fetch!(&1, key)}")
          {"#{label} aus Items: #{values} – #{advice}.", targets}
        else
          {"#{names(targets)} #{if length(targets) > 1, do: "sind Tanks", else: "ist ein Tank"} – #{advice}.",
           targets}
        end
    end
  end

  # Gegner mit nennenswertem Wert aus Items (größter zuerst); hat ihn keiner, die Tanks.
  defp tank_targets(enemies, key) do
    case Enum.filter(enemies, &(Map.fetch!(&1, key) >= @min_stat)) do
      [] -> enemies |> Enum.filter(& &1.tank?) |> by_danger()
      with_stat -> Enum.sort_by(with_stat, &{-Map.fetch!(&1, key), &1.champion_name})
    end
  end

  defp healers(enemies) do
    kit = enemies |> Enum.filter(&(&1.healing == :kit)) |> by_danger()
    vamps = enemies |> Enum.filter(&(&1.healing == :items)) |> by_danger()
    kit ++ vamps
  end

  defp bursters(enemies), do: enemies |> Enum.filter(&(&1.burst > 0)) |> by_danger()

  defp by_danger(enemies), do: Enum.sort_by(enemies, &{-&1.danger, &1.champion_name})

  # Der stärkste Gegner (Items, Level, K/D/A), wenn er deutlich über dem Ø liegt.
  defp strongest([%EnemyThreat{danger: danger} = top | _]) when danger >= @fed_danger,
    do: " – #{top.champion_name} ist am stärksten"

  defp strongest(_targets), do: ""

  # Gefüttert = deutlich stärker als der Gegner-Ø und mehr Kills als Tode.
  defp fed_suffix(targets) do
    case Enum.filter(targets, &(&1.danger >= @fed_danger and &1.kills > &1.deaths)) do
      [] ->
        ""

      fed ->
        " (" <>
          Enum.map_join(fed, ", ", &"#{&1.champion_name} ist #{&1.kills}/#{&1.deaths}") <> ")"
    end
  end

  defp names([]), do: "dem Gegnerteam"

  defp names(enemies) do
    case Enum.map(enemies, & &1.champion_name) do
      [single] -> single
      list -> Enum.join(Enum.drop(list, -1), ", ") <> " und " <> List.last(list)
    end
  end

  defp plural(1, one, _many), do: one
  defp plural(_n, _one, many), do: many
end
