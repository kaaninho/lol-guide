defmodule ElixirLolCode.LiveClient.Core do
  @moduledoc """
  Functional Core für die Live Client Data API. Nur reine Funktionen:
  rohes `allgamedata`-JSON → `LiveClient.Snapshot`.

  Zuordnung „ich“: `activePlayer` (Riot-ID aus `riotId`, sonst `riotIdGameName#riotIdTagLine`,
  sonst `summonerName`) wird in `allPlayers` gesucht (gleiche Felder, Groß-/Kleinschreibung
  egal). Ältere Clients liefern nur `summonerName` ohne Tag – dann wird nur der Name verglichen.
  """

  alias ElixirLolCode.LiveClient.{Player, Snapshot}

  @raw_champion_prefix "game_character_displayname_"

  @doc """
  Rohes `allgamedata` → `{:ok, Snapshot}`. `champion_names` (`%{id => Anzeigename}`,
  siehe `Champions`) dient als Rückfall, wenn `rawChampionName` fehlt.
  """
  @spec snapshot(term(), %{optional(String.t()) => String.t()}) ::
          {:ok, Snapshot.t()} | {:error, :invalid_game_data}
  def snapshot(raw, champion_names \\ %{})

  def snapshot(%{"allPlayers" => players} = raw, champion_names) when is_list(players) do
    ids_by_name = Map.new(champion_names, fn {id, name} -> {normalize(name), id} end)
    active = if is_map(raw["activePlayer"]), do: raw["activePlayer"], else: %{}
    active_riot_id = riot_id(active)

    players = for %{} = p <- players, do: player(p, ids_by_name)
    me = find_me(players, active_riot_id)

    {allies, enemies} =
      case me do
        nil ->
          {[], []}

        me ->
          others = Enum.reject(players, &(&1 == me))
          Enum.split_with(others, &(&1.team == me.team))
      end

    {:ok,
     %Snapshot{
       active_riot_id: active_riot_id,
       me: me,
       game_mode: get_in_map(raw, ["gameData", "gameMode"]),
       game_time: number(get_in_map(raw, ["gameData", "gameTime"]), 0.0) * 1.0,
       current_gold: active |> Map.get("currentGold") |> number(0) |> floor(),
       level: integer(active["level"]),
       allies: allies,
       enemies: enemies
     }}
  end

  def snapshot(_raw, _champion_names), do: {:error, :invalid_game_data}

  @doc """
  Gehört der Snapshot zum Spieler mit dieser Riot-ID ("Name#TAG")? Vergleich ohne
  Groß-/Kleinschreibung und umgebende Leerzeichen; liefert der Client keinen Tag, zählt
  nur der Name.
  """
  @spec belongs_to?(Snapshot.t(), String.t()) :: boolean()
  def belongs_to?(%Snapshot{active_riot_id: nil}, _riot_id), do: false

  def belongs_to?(%Snapshot{active_riot_id: active}, riot_id) when is_binary(riot_id) do
    same_riot_id?(active, riot_id)
  end

  def belongs_to?(_snapshot, _riot_id), do: false

  defp same_riot_id?(a, b) do
    case {split(a), split(b)} do
      {{name, nil}, {other, _}} -> name == other
      {{name, _}, {other, nil}} -> name == other
      pair -> elem(pair, 0) == elem(pair, 1)
    end
  end

  defp split(riot_id) do
    case String.split(normalize(riot_id), "#") do
      [name] -> {name, nil}
      parts -> {parts |> Enum.drop(-1) |> Enum.join("#") |> String.trim(), List.last(parts)}
    end
  end

  defp find_me(_players, nil), do: nil

  defp find_me(players, active_riot_id) do
    Enum.find(players, &(&1.riot_id && same_riot_id?(&1.riot_id, active_riot_id)))
  end

  defp player(raw, ids_by_name) do
    champion_name = string(raw["championName"])

    %Player{
      riot_id: riot_id(raw),
      game_name: string(raw["riotIdGameName"]) || name_part(riot_id(raw)),
      tag_line: string(raw["riotIdTagLine"]) || tag_part(riot_id(raw)),
      champion_name: champion_name,
      champion_id: champion_id(raw["rawChampionName"], champion_name, ids_by_name),
      team: team(raw["team"]),
      position: string(raw["position"]),
      level: integer(raw["level"]),
      items: items(raw["items"]),
      kills: integer(get_in_map(raw, ["scores", "kills"])),
      deaths: integer(get_in_map(raw, ["scores", "deaths"])),
      assists: integer(get_in_map(raw, ["scores", "assists"])),
      creep_score: integer(get_in_map(raw, ["scores", "creepScore"])),
      ward_score: number(get_in_map(raw, ["scores", "wardScore"]), 0.0) * 1.0,
      dead?: raw["isDead"] == true,
      bot?: raw["isBot"] == true
    }
  end

  defp riot_id(raw) do
    cond do
      (id = string(raw["riotId"])) && id =~ "#" ->
        id

      (name = string(raw["riotIdGameName"])) && string(raw["riotIdTagLine"]) ->
        "#{name}##{raw["riotIdTagLine"]}"

      true ->
        string(raw["riotId"]) || string(raw["summonerName"])
    end
  end

  defp name_part(nil), do: nil
  defp name_part(riot_id), do: riot_id |> String.split("#") |> hd()

  defp tag_part(nil), do: nil

  defp tag_part(riot_id) do
    case String.split(riot_id, "#") do
      [_] -> nil
      parts -> List.last(parts)
    end
  end

  defp champion_id(@raw_champion_prefix <> id, _name, _ids) when id != "", do: id

  defp champion_id(_raw, name, ids_by_name) when is_binary(name),
    do: Map.get(ids_by_name, normalize(name))

  defp champion_id(_raw, _name, _ids), do: nil

  defp team("ORDER"), do: :order
  defp team("CHAOS"), do: :chaos
  defp team(_), do: :unknown

  defp items(items) when is_list(items) do
    items
    |> Enum.filter(&(is_map(&1) and is_integer(&1["itemID"]) and &1["itemID"] > 0))
    |> Enum.sort_by(&integer(&1["slot"]))
    |> Enum.map(& &1["itemID"])
  end

  defp items(_items), do: []

  defp normalize(string), do: string |> String.trim() |> String.downcase()

  defp string(value) when is_binary(value) and value != "", do: value
  defp string(_value), do: nil

  defp integer(value) when is_integer(value) and value >= 0, do: value
  defp integer(value) when is_float(value) and value >= 0, do: trunc(value)
  defp integer(_value), do: 0

  defp number(value, _default) when is_number(value), do: max(value, 0)
  defp number(_value, default), do: default

  defp get_in_map(map, [key | rest]) when is_map(map), do: get_in_map(Map.get(map, key), rest)
  defp get_in_map(value, []), do: value
  defp get_in_map(_value, _keys), do: nil
end
