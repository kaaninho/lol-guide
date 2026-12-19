defmodule ElixirLolCode.StaticData do
  @moduledoc """
  Imperative Shell für statische Spieldaten der Build-Analyse: Items, Runen,
  Beschwörerzauber und Champion-Profile (Data Dragon, de_DE). Lädt jede Datei einmal pro Version über den
  Port `GameData`, übersetzt sie mit `StaticData.Core` und cacht das Ergebnis in
  `:persistent_term` (wie `Champions`). Schlägt das Laden fehl, gibt es eine leere Map
  und nach #{div(600_000, 60_000)} Minuten einen neuen Versuch.
  """

  alias ElixirLolCode.Ports.GameData
  alias ElixirLolCode.StaticData.Core

  require Logger

  @retry_after_ms 600_000

  @doc "Items der Version (`%{id => %{name, image, gold, base, finished, from, into, tags, stats}}`)."
  @spec items(String.t()) :: Core.items()
  def items(version), do: cached(:items, version, &Core.items_from_item_json/1)

  @doc "Runenbäume und Runen der Version (`%{id => %{name, icon}}`)."
  @spec runes(String.t()) :: Core.runes()
  def runes(version), do: cached(:runes, version, &Core.runes_from_json/1)

  @doc "Beschwörerzauber der Version (`%{id => %{name, image}}`)."
  @spec summoner_spells(String.t()) :: Core.spells()
  def summoner_spells(version), do: cached(:summoner_spells, version, &Core.spells_from_json/1)

  @doc "Champion-Profile der Version (`%{id => %{name, tags, attack, magic, defense}}`)."
  @spec champions(String.t()) :: Core.champions()
  def champions(version), do: cached(:champions, version, &Core.champions_from_json/1)

  @doc "Leert den Cache (für Tests)."
  @spec clear_cache() :: :ok
  def clear_cache do
    for {{__MODULE__, _, _, _} = key, _} <- :persistent_term.get(),
        do: :persistent_term.erase(key)

    :ok
  end

  defp cached(kind, version, parse) do
    key = {__MODULE__, GameData.impl(), kind, version}

    case :persistent_term.get(key, nil) do
      {:ok, value} -> value
      {:failed, at} -> if stale?(at), do: load(key, kind, version, parse), else: %{}
      nil -> load(key, kind, version, parse)
    end
  end

  defp load(key, kind, version, parse) do
    case apply(GameData.impl(), kind, [version]) do
      {:ok, raw} ->
        value = parse.(raw)
        :persistent_term.put(key, {:ok, value})
        value

      {:error, reason} ->
        Logger.warning("Data Dragon #{kind} for #{version} unavailable: #{inspect(reason)}")
        :persistent_term.put(key, {:failed, System.monotonic_time(:millisecond)})
        %{}
    end
  end

  defp stale?(at), do: System.monotonic_time(:millisecond) - at > @retry_after_ms
end
