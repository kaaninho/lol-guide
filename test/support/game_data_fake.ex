defmodule ElixirLolCode.Adapters.GameDataFake do
  @moduledoc "Test-Adapter für `Ports.GameData` mit einem kleinen festen `champion.json`."
  @behaviour ElixirLolCode.Ports.GameData

  # {id, numerischer key, Anzeigename, Tags, {attack, magic, defense}} wie in champion.json
  @champions [
    {"Ahri", "103", "Ahri", ["Mage", "Assassin"], {3, 8, 4}},
    {"AurelionSol", "136", "Aurelion Sol", ["Mage"], {2, 8, 3}},
    {"Chogath", "31", "Cho'Gath", ["Tank", "Mage"], {3, 7, 7}},
    {"MonkeyKing", "62", "Wukong", ["Fighter", "Tank"], {8, 2, 5}},
    {"Lux", "99", "Lux", ["Mage", "Support"], {2, 9, 4}},
    {"Garen", "86", "Garen", ["Fighter", "Tank"], {7, 1, 7}},
    {"LeeSin", "64", "Lee Sin", ["Fighter", "Assassin"], {8, 3, 5}},
    {"Jinx", "222", "Jinx", ["Marksman"], {9, 4, 2}},
    {"Thresh", "412", "Thresh", ["Support", "Tank"], {5, 6, 6}},
    {"Zed", "238", "Zed", ["Assassin"], {9, 1, 2}},
    {"Fiddlesticks", "9", "Fiddlesticks", ["Mage", "Support"], {2, 9, 3}}
  ]

  @impl true
  def champions("0.0.0"), do: {:error, :not_found}

  def champions(_version) do
    {:ok,
     %{
       "type" => "champion",
       "data" =>
         Map.new(@champions, fn {id, key, name, tags, {attack, magic, defense}} ->
           {id,
            %{
              "id" => id,
              "key" => key,
              "name" => name,
              "tags" => tags,
              "info" => %{"attack" => attack, "magic" => magic, "defense" => defense}
            }}
         end)
     }}
  end

  # --- Items, Runen, Beschwörerzauber (Build-Analyse) ---------------------

  # id => {Name, Gesamtgold, Kombinationspreis, from, into, Tags, kaufbar?}
  @items %{
    "1026" =>
      {"Explosionszauberstab", 850, 850, [], ["3089", "3157", "6655"], ["SpellDamage"], true},
    "1052" =>
      {"Verstärkender Foliant", 400, 400, [], ["3916", "4645", "6655"], ["SpellDamage"], true},
    "1056" => {"Dorans Ring", 400, 400, [], [], ["Lane", "Mana"], true},
    "1058" => {"Unnötig großer Stab", 1200, 1200, [], ["3089", "4645"], ["SpellDamage"], true},
    "2003" => {"Heiltrank", 50, 50, [], [], ["Consumable"], true},
    "3020" => {"Zauberschuhe", 1100, 800, [], [], ["Boots"], true},
    "3072" => {"Blutdürster", 3400, 3400, [], [], ["Damage", "LifeSteal"], true},
    "3089" => {"Rabadons Todeshaube", 3600, 1550, ["1058", "1026"], [], ["SpellDamage"], true},
    "3157" => {"Zhonyas Stundenglas", 3250, 2400, ["1026"], [], ["Armor", "SpellDamage"], true},
    "3363" => {"Weitsicht-Änderung", 0, 0, [], [], ["Trinket", "Vision"], true},
    "3916" => {"Vergessenheitskugel", 800, 400, ["1052"], ["3165"], ["SpellDamage"], true},
    "3165" =>
      {"Morellonomicon", 2850, 950, ["3916", "1026"], [], ["SpellDamage", "Health"], true},
    "4645" => {"Schattenflamme", 3200, 1600, ["1058", "1052"], [], ["SpellDamage"], true},
    "6655" =>
      {"Ludens Begleiter", 2750, 1500, ["1026", "1052"], [], ["SpellDamage", "Mana"], true},
    "3870" => {"Traumbringer", 2000, 2000, [], [], ["SpellDamage"], false}
  }

  # Ausgewählte Werte aus `stats` (item.json).
  @item_stats %{
    "1026" => %{"FlatMagicDamageMod" => 45},
    "1058" => %{"FlatMagicDamageMod" => 60},
    "3072" => %{"FlatPhysicalDamageMod" => 80, "PercentLifeStealMod" => 0.15},
    "3089" => %{"FlatMagicDamageMod" => 130},
    "3157" => %{"FlatMagicDamageMod" => 105, "FlatArmorMod" => 50},
    "3165" => %{"FlatMagicDamageMod" => 75, "FlatHPPoolMod" => 350},
    "4645" => %{"FlatMagicDamageMod" => 110},
    "6655" => %{"FlatMagicDamageMod" => 95}
  }

  @impl true
  def items("0.0.0"), do: {:error, :not_found}

  def items(_version) do
    data =
      Map.new(@items, fn {id, {name, gold, base, from, into, tags, purchasable}} ->
        {id,
         %{
           "name" => name,
           "from" => from,
           "into" => into,
           "tags" => tags,
           "image" => %{"full" => "#{id}.png"},
           "gold" => %{"total" => gold, "base" => base, "purchasable" => purchasable},
           "maps" => %{"11" => true, "12" => true},
           "stats" => Map.get(@item_stats, id, %{})
         }}
      end)

    {:ok, %{"type" => "item", "data" => data}}
  end

  @impl true
  def runes("0.0.0"), do: {:error, :not_found}

  def runes(_version) do
    {:ok,
     [
       rune_style(8100, "Herrschaft", "7200_Domination.png", [{8112, "Elektrokution"}]),
       rune_style(8200, "Zauberei", "7202_Sorcery.png", [{8229, "Arkaner Komet"}]),
       rune_style(8000, "Präzision", "7201_Precision.png", [{8010, "Eroberer"}]),
       rune_style(8300, "Inspiration", "7203_Whimsy.png", [{8351, "Gletscherverstärkung"}])
     ]}
  end

  defp rune_style(id, name, icon, keystones) do
    %{
      "id" => id,
      "key" => name,
      "name" => name,
      "icon" => "perk-images/Styles/#{icon}",
      "slots" => [
        %{
          "runes" =>
            for {rune_id, rune_name} <- keystones do
              %{
                "id" => rune_id,
                "key" => rune_name,
                "name" => rune_name,
                "icon" => "perk-images/Styles/#{rune_id}.png"
              }
            end
        }
      ]
    }
  end

  @spells %{
    "SummonerFlash" => {"4", "Blitz"},
    "SummonerDot" => {"14", "Entzünden"},
    "SummonerTeleport" => {"12", "Teleportation"},
    "SummonerExhaust" => {"3", "Erschöpfung"}
  }

  @impl true
  def summoner_spells("0.0.0"), do: {:error, :not_found}

  def summoner_spells(_version) do
    data =
      Map.new(@spells, fn {id, {key, name}} ->
        {id, %{"id" => id, "key" => key, "name" => name, "image" => %{"full" => "#{id}.png"}}}
      end)

    {:ok, %{"type" => "summoner", "data" => data}}
  end
end
