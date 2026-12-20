defmodule ElixirLolCode.Ports.PickSnapshotStore do
  @moduledoc """
  Port für Mitschriften der Champion-Auswahl (`ElixirLolCode.PickFeedback.Snapshot`,
  Tabelle `pick_snapshots`). Adapter: `ElixirLolCode.Adapters.PickSnapshotStoreEcto`
  (SQLite) und `ElixirLolCode.Adapters.PickSnapshotStoreMemory` (Tests).

  Der Adapter speichert nur; welche Mitschrift ersetzt wird und die Zuordnung zu Spielen
  entscheidet `ElixirLolCode.PickFeedback.Core`.
  """

  alias ElixirLolCode.PickFeedback.Snapshot

  @doc """
  Mitschriften eines Spielers, älteste zuerst. Option `since: DateTime` – nur Mitschriften
  mit `locked_at >= since`.
  """
  @callback list_snapshots(puuid :: String.t(), opts :: keyword()) :: [Snapshot.t()]

  @doc """
  Speichert eine Mitschrift: ohne `id` neu (liefert sie mit `id`), mit `id` ersetzt sie alle
  Felder der vorhandenen Zeile desselben Spielers (fehlt sie → `{:error, :not_found}`).
  """
  @callback put_snapshot(Snapshot.t()) :: {:ok, Snapshot.t()} | {:error, term()}

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :pick_snapshot_store)
end
