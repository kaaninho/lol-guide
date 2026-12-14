defmodule ElixirLolCode.Ports.BuildStore do
  @moduledoc """
  Port für abgeleitete Builds (`Builds.PlayerBuild`, eine Zeile pro Match und Spieler).
  Adapter: `ElixirLolCode.Adapters.BuildStoreEcto` (SQLite) und
  `ElixirLolCode.Adapters.BuildStoreMemory` (Tests).

  Die Zeilen sind aus gespeicherten Roh-Daten abgeleitet und jederzeit neu ableitbar;
  `store_builds/1` ersetzt deshalb bestehende Zeilen gleicher `(match_id, puuid)`.
  """

  alias ElixirLolCode.Builds.PlayerBuild

  @doc "Match-IDs, für die der Build des Spielers schon abgeleitet ist."
  @callback derived_match_ids(puuid :: String.t()) :: MapSet.t(String.t())

  @doc "Speichert Builds (Upsert pro `(match_id, puuid)`)."
  @callback store_builds([PlayerBuild.t()]) :: :ok | {:error, term()}

  @doc """
  Alle Builds eines Spielers, nach `ended_at` absteigend (dann `match_id` absteigend).
  Option `champion_name`: nur Builds dieses eigenen Champions.
  """
  @callback builds(puuid :: String.t(), opts :: keyword()) :: [PlayerBuild.t()]

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :build_store)
end
