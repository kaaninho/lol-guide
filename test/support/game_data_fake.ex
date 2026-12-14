defmodule ElixirLolCode.Adapters.GameDataFake do
  @moduledoc "Test-Adapter für `Ports.GameData` mit einem kleinen festen `champion.json`."
  @behaviour ElixirLolCode.Ports.GameData

  # {id, numerischer key, Anzeigename} wie in Data Dragons champion.json
  @champions [
    {"Ahri", "103", "Ahri"},
    {"AurelionSol", "136", "Aurelion Sol"},
    {"Chogath", "31", "Cho'Gath"},
    {"MonkeyKing", "62", "Wukong"},
    {"Lux", "99", "Lux"},
    {"Garen", "86", "Garen"},
    {"LeeSin", "64", "Lee Sin"},
    {"Jinx", "222", "Jinx"},
    {"Thresh", "412", "Thresh"},
    {"Zed", "238", "Zed"}
  ]

  @impl true
  def champions("0.0.0"), do: {:error, :not_found}

  def champions(_version) do
    {:ok,
     %{
       "type" => "champion",
       "data" =>
         Map.new(@champions, fn {id, key, name} ->
           {id, %{"id" => id, "key" => key, "name" => name}}
         end)
     }}
  end

  # --- Items, Runen, Beschwörerzauber (Build-Analyse) ---------------------

  # id => {Name, Gesamtgold, into, Tags, kaufbar?}
  @items %{
    "1056" => {"Dorans Ring", 400, [], ["Lane", "Mana"], true},
    "1058" => {"Unnötig großer Stab", 1200, ["3089", "4645"], ["SpellDamage"], true},
    "2003" => {"Heiltrank", 50, [], ["Consumable"], true},
    "3020" => {"Zauberschuhe", 1100, [], ["Boots"], true},
    "3089" => {"Rabadons Todeshaube", 3600, [], ["SpellDamage"], true},
    "3157" => {"Zhonyas Stundenglas", 3250, [], ["Armor", "SpellDamage"], true},
    "3363" => {"Weitsicht-Änderung", 0, [], ["Trinket", "Vision"], true},
    "4645" => {"Schattenflamme", 3200, [], ["SpellDamage"], true},
    "6655" => {"Ludens Begleiter", 2750, [], ["SpellDamage", "Mana"], true},
    "3870" => {"Traumbringer", 2000, [], ["SpellDamage"], false}
  }

  @impl true
  def items("0.0.0"), do: {:error, :not_found}

  def items(_version) do
    data =
      Map.new(@items, fn {id, {name, gold, into, tags, purchasable}} ->
        {id,
         %{
           "name" => name,
           "into" => into,
           "tags" => tags,
           "image" => %{"full" => "#{id}.png"},
           "gold" => %{"total" => gold, "purchasable" => purchasable},
           "maps" => %{"11" => true, "12" => true}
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
