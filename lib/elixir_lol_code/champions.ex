defmodule ElixirLolCode.Champions do
  @moduledoc """
  Imperative Shell für Champion-Anzeigenamen: lädt `champion.json` einmal pro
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
  def names(version) do
    key = {__MODULE__, GameData.impl(), version}

    case :persistent_term.get(key, nil) do
      {:ok, names} -> names
      {:failed, at} -> if stale?(at), do: load(key, version), else: %{}
      nil -> load(key, version)
    end
  end

  @doc "Anzeigename einer Champion-ID (siehe `Champions.Core.display_name/2`)."
  defdelegate display_name(names, id), to: Core

  @doc "`{Anzeigename, ID}`-Paare für Auswahlfelder (siehe `Champions.Core.select_options/2`)."
  defdelegate select_options(names, ids), to: Core

  @doc "Leert den Cache (für Tests)."
  @spec clear_cache() :: :ok
  def clear_cache do
    for {{__MODULE__, _, _} = key, _} <- :persistent_term.get(), do: :persistent_term.erase(key)
    :ok
  end

  defp load(key, version) do
    case GameData.impl().champions(version) do
      {:ok, raw} ->
        names = Core.names_from_champion_json(raw)
        :persistent_term.put(key, {:ok, names})
        names

      {:error, reason} ->
        Logger.warning("Champion names for #{version} unavailable: #{inspect(reason)}")
        :persistent_term.put(key, {:failed, System.monotonic_time(:millisecond)})
        %{}
    end
  end

  defp stale?(at), do: System.monotonic_time(:millisecond) - at > @retry_after_ms
end
