defmodule ElixirLolCode.Champions.Core do
  @moduledoc """
  Functional Core für Champion-Anzeigenamen. Nur reine Funktionen.

  Riot liefert in Matches interne IDs ("AurelionSol", "Chogath", "MonkeyKing").
  Angezeigt werden die Namen aus Data Dragon ("Aurelion Sol", "Cho'Gath", "Wukong").
  """

  @type names :: %{optional(String.t()) => String.t()}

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
  def display_name(names, id), do: Map.get(names, id) || humanize(id)

  @doc ~S|Teilt CamelCase-IDs an Großbuchstaben ("XinZhao" → "Xin Zhao").|
  @spec humanize(String.t()) :: String.t()
  def humanize(id), do: String.replace(id, ~r/(?<=[a-z])(?=[A-Z])/, " ")

  @doc "`{Anzeigename, ID}`-Paare für Auswahlfelder, nach Anzeigename sortiert."
  @spec select_options(names(), [String.t()]) :: [{String.t(), String.t()}]
  def select_options(names, ids) do
    ids |> Enum.map(&{display_name(names, &1), &1}) |> Enum.sort_by(&String.downcase(elem(&1, 0)))
  end
end
