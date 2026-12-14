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

  @type item :: %{
          name: String.t(),
          image: String.t(),
          gold: non_neg_integer(),
          finished: boolean()
        }
  @type items :: %{optional(non_neg_integer()) => item()}
  @type rune :: %{name: String.t(), icon: String.t() | nil}
  @type runes :: %{optional(non_neg_integer()) => rune()}
  @type spell :: %{name: String.t(), image: String.t()}
  @type spells :: %{optional(non_neg_integer()) => spell()}

  @doc "Mindestpreis (Gesamtgold) eines fertigen Items."
  @spec finished_min_gold() :: pos_integer()
  def finished_min_gold, do: @finished_min_gold

  @doc "Rohes `item.json` → `%{item_id => %{name, image, gold, finished}}`."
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
         finished: finished_item?(raw)
       }}
    end
  end

  def items_from_item_json(_raw), do: %{}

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

  defp gold_total(raw) do
    case get_in(raw, ["gold", "total"]) do
      total when is_integer(total) and total >= 0 -> total
      _ -> 0
    end
  end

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
