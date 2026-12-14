defmodule ElixirLolCode.Ports.RankHistoryStore do
  @moduledoc """
  Port zur Persistenz des LP-/Rangverlaufs (`ElixirLolCode.RankHistory.Snapshot`).
  Adapter: `ElixirLolCode.Adapters.RankHistoryStoreEcto` (SQLite) und
  `ElixirLolCode.Adapters.RankHistoryStoreMemory` (Tests).

  Der Adapter speichert nur. Ob eine Aufnahme gespeichert wird (nur bei Änderung
  gegenüber `latest_snapshot/2`), entscheidet `RankHistory.Core.changed?/2`.
  """

  alias ElixirLolCode.RankHistory.Snapshot

  @doc "Speichert eine Aufnahme (ohne eigene Prüfung auf Duplikate)."
  @callback record_snapshot(Snapshot.t()) :: :ok | {:error, term()}

  @doc "Jüngste Aufnahme eines Spielers in einer Queue (oder `nil`)."
  @callback latest_snapshot(puuid :: String.t(), queue :: Snapshot.queue()) :: Snapshot.t() | nil

  @doc """
  Aufnahmen eines Spielers in einer Queue, aufsteigend nach `recorded_at`.
  Optionen: `since` (DateTime, inklusive), `limit` (die jüngsten N, weiterhin aufsteigend).
  """
  @callback snapshots(puuid :: String.t(), queue :: Snapshot.queue(), opts :: keyword()) ::
              [Snapshot.t()]

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :rank_history_store)
end
