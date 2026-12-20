defmodule ElixirLolCode.Champions do
  @moduledoc """
  Imperative Shell für Champion-Anzeigenamen und Key→ID-Zuordnung: lädt `champion.json` einmal pro
  Data-Dragon-Version über den Port `GameData` und cacht das Ergebnis in
  `:persistent_term`. Schlägt das Laden fehl, gibt es eine leere Map (die Anzeige
  fällt dann auf lesbar gemachte IDs zurück) und nach #{div(600_000, 60_000)} Minuten
  einen neuen Versuch.
  """

  alias ElixirLolCode.Champions.Core
  alias ElixirLolCode.Ports.GameData

  require Logger

  @retry_after_ms 600_000
  @fallback_version "16.24.1"

  @doc "`%{id => Anzeigename}` für die konfigurierte Data-Dragon-Version."
  @spec names() :: Core.names()
  def names, do: names(Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version))

  @spec names(String.t()) :: Core.names()
  def names(version), do: version |> cached() |> Map.fetch!(:names)

  @doc """
  `%{numerischer Key => Champion-ID}` (z. B. `%{"103" => "Ahri"}`) für die konfigurierte
  Data-Dragon-Version; gleicher Cache wie `names/0`.
  """
  @spec ids_by_key() :: Core.ids_by_key()
  def ids_by_key,
    do: ids_by_key(Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version))

  @spec ids_by_key(String.t()) :: Core.ids_by_key()
  def ids_by_key(version), do: version |> cached() |> Map.fetch!(:ids_by_key)

  @empty %{names: %{}, ids_by_key: %{}}

  defp cached(version) do
    key = {__MODULE__, GameData.impl(), version}

    case :persistent_term.get(key, nil) do
      {:ok, data} -> data
      {:failed, at} -> if stale?(at), do: load(key, version), else: @empty
      nil -> load(key, version)
    end
  end

  @doc "Anzeigename einer Champion-ID (siehe `Champions.Core.display_name/2`)."
  defdelegate display_name(names, id), to: Core

  @doc "`{Anzeigename, ID}`-Paare für Auswahlfelder (siehe `Champions.Core.select_options/2`)."
  defdelegate select_options(names, ids), to: Core

  @doc "Kanonische Champion-ID (siehe `Champions.Core.canonical_id/2`)."
  defdelegate canonical_id(names, id), to: Core

  @doc "Kanonische Champion-ID ohne Namen (siehe `Champions.Core.canonical_id/1`)."
  defdelegate canonical_id(id), to: Core

  @doc "Alle bekannten Schreibweisen einer Champion-ID (siehe `Champions.Core.spellings/1`)."
  defdelegate spellings(id), to: Core

  @doc "Reihenfolge für die Champion-Suche (siehe `Champions.Core.search_ids/2`)."
  defdelegate search_ids(names, preferred), to: Core

  @doc "Champion-Suche mit Präfix- vor Teiltreffern (siehe `Champions.Core.search/4`)."
  defdelegate search(names, ids, query, limit), to: Core

  @doc "Champion-ID zu einem numerischen Key (siehe `Champions.Core.id_for_key/2`)."
  defdelegate id_for_key(ids_by_key, key), to: Core

  @doc "Leert den Cache (für Tests)."
  @spec clear_cache() :: :ok
  def clear_cache do
    for {{__MODULE__, _, _} = key, _} <- :persistent_term.get(), do: :persistent_term.erase(key)
    :ok
  end

  defp load(key, version) do
    case GameData.impl().champions(version) do
      {:ok, raw} ->
        data = %{names: Core.names_from_champion_json(raw), ids_by_key: Core.ids_by_key(raw)}
        :persistent_term.put(key, {:ok, data})
        data

      {:error, reason} ->
        Logger.warning("Champion names for #{version} unavailable: #{inspect(reason)}")
        :persistent_term.put(key, {:failed, System.monotonic_time(:millisecond)})
        @empty
    end
  end

  defp stale?(at), do: System.monotonic_time(:millisecond) - at > @retry_after_ms
end
