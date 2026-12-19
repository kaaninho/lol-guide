defmodule ElixirLolCode.StaticData.Core do
  @moduledoc """
  Functional Core für statische Spieldaten der Build-Analyse (Items, Runen,
  Beschwörerzauber aus Data Dragon). Nur reine Funktionen: rohes JSON rein, kleine
  Nachschlage-Maps raus. Unbrauchbare Einträge werden ignoriert.

  ## Fertiges Item

  Ein Item gilt als „fertig“ (legendär, Teil eines Item-Kerns), wenn ALLE Bedingungen gelten:

  - es baut in nichts weiter (`into` fehlt oder ist leer),
  - es ist im Shop kaufbar (`gold.purchasable` ist nicht `false`, `inStore` nicht `false`),
  - Gesamtpreis `gold.total` ≥ 2000 Gold (schließt Stiefel, Starter-Items, Tränke,
    Trinkets und Komponenten aus),
  - es ist auf der Kluft der Beschwörer verfügbar (`maps["11"]` nicht `false`),
  - keine Verbrauchsgegenstände/Trinkets (Tags `Consumable`/`Trinket`) und keine
    Champion- bzw. Ornn-Spezialitems (`requiredChampion`/`requiredAlly`).
  """

  @finished_min_gold 2000
  @summoners_rift "11"

  @typedoc """
  Ein Item. `gold` = Gesamtpreis, `base` = Kombinationspreis (Gesamtpreis minus
  Komponenten), `from`/`into` = Rezeptbaum (Item-IDs), `tags` = Data-Dragon-Tags
  (z. B. "Armor", "SpellBlock", "LifeSteal"), `stats` = numerische Data-Dragon-Werte
  (z. B. `"FlatArmorMod" => 40`, `"FlatHPPoolMod" => 350`; fehlt → `%{}`).
  """
  @type item :: %{
          name: String.t(),
          image: String.t(),
          gold: non_neg_integer(),
          base: non_neg_integer(),
          finished: boolean(),
          from: [non_neg_integer()],
          into: [non_neg_integer()],
          tags: [String.t()],
          stats: %{optional(String.t()) => number()}
        }
  @type items :: %{optional(non_neg_integer()) => item()}
  @type rune :: %{name: String.t(), icon: String.t() | nil}
  @type runes :: %{optional(non_neg_integer()) => rune()}
  @type spell :: %{name: String.t(), image: String.t()}
  @type spells :: %{optional(non_neg_integer()) => spell()}

  @doc "Mindestpreis (Gesamtgold) eines fertigen Items."
  @spec finished_min_gold() :: pos_integer()
  def finished_min_gold, do: @finished_min_gold

  @doc "Rohes `item.json` → `%{item_id => %{name, image, gold, base, finished, from, into, tags, stats}}`."
  @spec items_from_item_json(term()) :: items()
  def items_from_item_json(%{"data" => data}) when is_map(data) do
    for {raw_id, %{"name" => name} = raw} <- data,
        is_binary(name),
        {id, ""} <- [Integer.parse(to_string(raw_id))],
        into: %{} do
      {id,
       %{
         name: name,
         image: get_in(raw, ["image", "full"]) || "#{id}.png",
         gold: gold_total(raw),
         base: gold_value(raw, "base") || gold_total(raw),
         finished: finished_item?(raw),
         from: id_list(raw["from"]),
         into: id_list(raw["into"]),
         tags: Enum.filter(List.wrap(raw["tags"]), &is_binary/1),
         stats: stats(raw["stats"])
       }}
    end
  end

  def items_from_item_json(_raw), do: %{}

  defp stats(stats) when is_map(stats) do
    for {key, value} <- stats,
        is_binary(key),
        is_number(value),
        value != 0,
        into: %{},
        do: {key, value}
  end

  defp stats(_stats), do: %{}

  @doc "Ist der rohe `item.json`-Eintrag ein fertiges Item? (Definition siehe Moduldoku.)"
  @spec finished_item?(map()) :: boolean()
  def finished_item?(raw) when is_map(raw) do
    gold = Map.get(raw, "gold", %{})
    tags = Map.get(raw, "tags", []) || []

    Map.get(raw, "into", []) in [nil, []] and
      Map.get(gold, "purchasable") != false and
      Map.get(raw, "inStore") != false and
      gold_total(raw) >= @finished_min_gold and
      get_in(raw, ["maps", @summoners_rift]) != false and
      not Enum.any?(tags, &(&1 in ["Consumable", "Trinket"])) and
      Map.get(raw, "consumed") != true and
      is_nil(Map.get(raw, "requiredChampion")) and
      is_nil(Map.get(raw, "requiredAlly"))
  end

  def finished_item?(_raw), do: false

  defp gold_total(raw), do: gold_value(raw, "total") || 0

  defp gold_value(raw, key) do
    case raw do
      %{"gold" => %{^key => value}} when is_integer(value) and value >= 0 -> value
      _ -> nil
    end
  end

  defp id_list(ids) when is_list(ids) do
    for id <- ids, {int, ""} <- [Integer.parse(to_string(id))], do: int
  end

  defp id_list(_ids), do: []

  @typedoc """
  Champion-Profil aus `champion.json`: Anzeigename, Rollen-Tags ("Mage", "Tank", …) und
  Riots grobe Einstufung 0–10 für Angriff (`attack`, körperlich), Magie (`magic`) und
  Verteidigung (`defense`).
  """
  @type champion :: %{
          name: String.t(),
          tags: [String.t()],
          attack: non_neg_integer(),
          magic: non_neg_integer(),
          defense: non_neg_integer()
        }
  @type champions :: %{optional(String.t()) => champion()}

  @doc "Rohes `champion.json` → `%{champion_id => %{name, tags, attack, magic, defense}}`."
  @spec champions_from_json(term()) :: champions()
  def champions_from_json(%{"data" => data}) when is_map(data) do
    for {_key, %{"id" => id, "name" => name} = raw} <- data,
        is_binary(id) and is_binary(name),
        into: %{} do
      info = if is_map(raw["info"]), do: raw["info"], else: %{}

      {id,
       %{
         name: name,
         tags: Enum.filter(List.wrap(raw["tags"]), &is_binary/1),
         attack: rating(info["attack"]),
         magic: rating(info["magic"]),
         defense: rating(info["defense"])
       }}
    end
  end

  def champions_from_json(_raw), do: %{}

  defp rating(value) when is_integer(value) and value >= 0, do: value
  defp rating(_value), do: 0

  @doc """
  Rohes `runesReforged.json` → `%{id => %{name, icon}}` für Runenbäume UND Runen
  (die IDs überschneiden sich nicht). `icon` ist der Pfad unter `/cdn/img/`.
  """
  @spec runes_from_json(term()) :: runes()
  def runes_from_json(styles) when is_list(styles) do
    styles
    |> Enum.filter(&is_map/1)
    |> Enum.flat_map(fn style ->
      perks =
        for %{"runes" => runes} when is_list(runes) <- Map.get(style, "slots", []) || [],
            rune <- runes,
            do: rune

      [style | perks]
    end)
    |> Enum.flat_map(fn
      %{"id" => id, "name" => name} = entry when is_integer(id) and is_binary(name) ->
        [{id, %{name: name, icon: Map.get(entry, "icon")}}]

      _ ->
        []
    end)
    |> Map.new()
  end

  def runes_from_json(_raw), do: %{}

  @doc "Rohes `summoner.json` → `%{numerische ID (\"key\") => %{name, image}}`."
  @spec spells_from_json(term()) :: spells()
  def spells_from_json(%{"data" => data}) when is_map(data) do
    for {_id, %{"key" => key, "name" => name} = raw} <- data,
        is_binary(name),
        {id, ""} <- [Integer.parse(to_string(key))],
        into: %{} do
      {id, %{name: name, image: get_in(raw, ["image", "full"]) || "#{raw["id"]}.png"}}
    end
  end

  def spells_from_json(_raw), do: %{}
end
