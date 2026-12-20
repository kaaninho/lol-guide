defmodule ElixirLolCode.Champions.Core do
  @moduledoc """
  Functional Core für Champion-Anzeigenamen. Nur reine Funktionen.

  Riot liefert in Matches interne IDs ("AurelionSol", "Chogath", "MonkeyKing").
  Angezeigt werden die Namen aus Data Dragon ("Aurelion Sol", "Cho'Gath", "Wukong").

  ## Kanonische IDs

  match-v5 (`championName`) und Data Dragon schreiben die IDs gleich – bis auf die
  Groß-/Kleinschreibung einzelner Champions (Riot „FiddleSticks“, Data Dragon
  „Fiddlesticks“). `canonical_id/2` bildet jede Schreibweise auf die Data-Dragon-ID ab;
  Listen, Icons und Anzeigenamen nutzen sie. Gespeicherte Daten bleiben unverändert, Lookups
  vergleichen deshalb ohne Groß-/Kleinschreibung (`same?/2`) bzw. fragen alle Schreibweisen
  ab (`spellings/1`). „MonkeyKing“ ist auch in Data Dragon die ID (Anzeige „Wukong“).
  """

  @type names :: %{optional(String.t()) => String.t()}

  # Data-Dragon-ID (klein) → {Data-Dragon-ID, abweichende Schreibweisen in match-v5}.
  # Greift auch ohne geladene Namen (Data Dragon nicht erreichbar) und für Bild-URLs.
  @known %{"fiddlesticks" => {"Fiddlesticks", ["FiddleSticks"]}}

  @doc "Rohes `champion.json` → `%{id => name}`. Unbrauchbare Einträge werden ignoriert."
  @spec names_from_champion_json(term()) :: names()
  def names_from_champion_json(%{"data" => data}) when is_map(data) do
    for {_key, %{"id" => id, "name" => name}} <- data,
        is_binary(id) and is_binary(name) and name != "",
        into: %{},
        do: {id, name}
  end

  def names_from_champion_json(_raw), do: %{}

  @typedoc ~s|Numerischer Champion-Key als String ("103") → Champion-ID ("Ahri").|
  @type ids_by_key :: %{optional(String.t()) => String.t()}

  @doc """
  Rohes `champion.json` → `%{key => id}` (z. B. `%{"103" => "Ahri"}`). Spectator- und
  Mastery-Endpunkte liefern nur numerische `championId`s; damit werden sie auf die
  Data-Dragon-IDs abgebildet. Unbrauchbare Einträge werden ignoriert.
  """
  @spec ids_by_key(term()) :: ids_by_key()
  def ids_by_key(%{"data" => data}) when is_map(data) do
    for {_name, %{"id" => id, "key" => key}} <- data,
        is_binary(id) and id != "" and is_binary(key) and key != "",
        into: %{},
        do: {key, id}
  end

  def ids_by_key(_raw), do: %{}

  @doc ~s|Champion-ID zu einem numerischen Key (Integer oder String), sonst `nil`.|
  @spec id_for_key(ids_by_key(), integer() | String.t() | nil) :: String.t() | nil
  def id_for_key(ids_by_key, key) when is_integer(key),
    do: Map.get(ids_by_key, Integer.to_string(key))

  def id_for_key(ids_by_key, key) when is_binary(key), do: Map.get(ids_by_key, key)
  def id_for_key(_ids_by_key, _key), do: nil

  @doc """
  Anzeigename für eine Champion-ID. Ohne Data-Dragon-Eintrag wird die ID lesbar
  gemacht ("AurelionSol" → "Aurelion Sol"). `nil`/"" bleiben `nil`.
  """
  @spec display_name(names(), String.t() | nil) :: String.t() | nil
  def display_name(_names, id) when id in [nil, ""], do: nil

  def display_name(names, id) do
    id = canonical_id(names, id)
    Map.get(names, id) || humanize(id)
  end

  @doc """
  Kanonische Champion-ID (Data Dragon) zu einer beliebigen Schreibweise: exakter Treffer in
  `names`, sonst Treffer ohne Groß-/Kleinschreibung, sonst bekannte Abweichung
  („FiddleSticks“ → „Fiddlesticks“), sonst unverändert. `nil`/"" bleiben gleich.
  """
  @spec canonical_id(names(), String.t() | nil) :: String.t() | nil
  def canonical_id(_names, id) when id in [nil, ""], do: id

  def canonical_id(names, id) when is_binary(id) do
    cond do
      Map.has_key?(names, id) -> id
      found = Enum.find(Map.keys(names), &same?(&1, id)) -> found
      true -> canonical_id(id)
    end
  end

  @doc "Wie `canonical_id/2`, nur mit den bekannten Abweichungen (ohne geladene Namen)."
  @spec canonical_id(String.t() | nil) :: String.t() | nil
  def canonical_id(id) when is_binary(id) do
    case Map.get(@known, String.downcase(id)) do
      {canonical, _others} -> canonical
      nil -> id
    end
  end

  def canonical_id(id), do: id

  @doc """
  Alle bekannten Schreibweisen einer Champion-ID, kanonische zuerst – für Abfragen in Stores
  mit Riot-Schreibweise: `"Fiddlesticks"` → `["Fiddlesticks", "FiddleSticks"]`.
  """
  @spec spellings(String.t()) :: [String.t()]
  def spellings(id) when is_binary(id) do
    case Map.get(@known, String.downcase(id)) do
      {canonical, others} -> Enum.uniq([canonical | others])
      nil -> [id]
    end
  end

  @doc "Derselbe Champion? Ohne Groß-/Kleinschreibung; `nil` passt zu nichts."
  @spec same?(String.t() | nil, String.t() | nil) :: boolean()
  def same?(a, b) when is_binary(a) and is_binary(b), do: String.downcase(a) == String.downcase(b)
  def same?(_a, _b), do: false

  @doc ~S|Teilt CamelCase-IDs an Großbuchstaben ("XinZhao" → "Xin Zhao").|
  @spec humanize(String.t()) :: String.t()
  def humanize(id), do: String.replace(id, ~r/(?<=[a-z])(?=[A-Z])/, " ")

  @doc """
  `{Anzeigename, ID}`-Paare für Auswahlfelder, nach Anzeigename sortiert; IDs kanonisch und
  eindeutig („FiddleSticks“ und „Fiddlesticks“ ergeben einen Eintrag).
  """
  @spec select_options(names(), [String.t()]) :: [{String.t(), String.t()}]
  def select_options(names, ids) do
    ids
    |> Enum.map(&canonical_id(names, &1))
    |> Enum.uniq()
    |> Enum.map(&{display_name(names, &1), &1})
    |> Enum.sort_by(&String.downcase(elem(&1, 0)))
  end

  # ---------------------------------------------------------------------------
  # Suche
  # ---------------------------------------------------------------------------

  @typedoc "Ein Treffer der Champion-Suche."
  @type option :: %{id: String.t(), name: String.t()}

  @doc """
  Reihenfolge für die Champion-Suche: `preferred` (z. B. die häufigsten eigenen Gegner)
  zuerst, danach alle übrigen Champions aus `names` nach Anzeigename. IDs kanonisch und
  eindeutig; leere Einträge fallen weg.
  """
  @spec search_ids(names(), [String.t() | nil]) :: [String.t()]
  def search_ids(names, preferred) do
    rest = names |> Map.keys() |> Enum.sort_by(&String.downcase(display_name(names, &1)))

    (preferred ++ rest)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.map(&canonical_id(names, &1))
    |> Enum.uniq()
  end

  @doc """
  Champion-Suche über `ids` (Reihenfolge = Vorrang, siehe `search_ids/2`), höchstens `limit`
  Treffer. Leere Suche → die ersten `limit` IDs. Sonst zählen Anzeigename und ID, beide
  normalisiert (`search_key/1`: ohne Groß-/Kleinschreibung, Akzente, Umlaut-Punkte,
  Apostrophe, Leer- und Sonderzeichen): erst Präfix-Treffer („khaz“ → Kha'Zix, „nunu“ →
  Nunu & Willump), dann Wortanfänge („sol“ → Aurelion Sol), dann Teiltreffer („zix“);
  innerhalb einer Stufe bleibt die Reihenfolge von `ids`.
  """
  @spec search(names(), [String.t()], String.t() | nil, pos_integer()) :: [option()]
  def search(names, ids, query, limit) do
    key = search_key(query || "")

    options =
      ids
      |> Enum.map(&canonical_id(names, &1))
      |> Enum.uniq()
      |> Enum.map(&%{id: &1, name: display_name(names, &1)})

    options
    |> then(fn options -> if key == "", do: options, else: matching(options, key) end)
    |> Enum.take(limit)
  end

  defp matching(options, key) do
    options
    |> Enum.flat_map(fn option ->
      case match_rank(option, key) do
        nil -> []
        rank -> [{rank, option}]
      end
    end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  defp match_rank(%{id: id, name: name}, key) do
    full = [search_key(name), search_key(id)]
    words = name |> String.split(~r/[\s&.\-\/]+/u, trim: true) |> Enum.map(&search_key/1)

    cond do
      Enum.any?(full, &String.starts_with?(&1, key)) -> 0
      Enum.any?(words, &String.starts_with?(&1, key)) -> 1
      Enum.any?(full, &String.contains?(&1, key)) -> 2
      true -> nil
    end
  end

  @doc """
  Suchschlüssel: klein, ohne Akzente und Umlaut-Punkte, nur Buchstaben und Ziffern
  („Kha'Zix“ → „khazix“, „Nunu & Willump“ → „nunuwillump“, „Kai’Sä“ → „kaisa“).
  """
  @spec search_key(String.t()) :: String.t()
  def search_key(text) when is_binary(text) do
    text
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]/, "")
  end
end
