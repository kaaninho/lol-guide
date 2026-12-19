defmodule ElixirLolCode.Ports.GoalsStore do
  @moduledoc """
  Port für Trainingsziele (`Goals.Goal`, Tabelle `goals`). Adapter:
  `ElixirLolCode.Adapters.GoalsStoreEcto` (SQLite) und `ElixirLolCode.Adapters.GoalsStoreMemory` (Tests).

  Der Adapter speichert nur; Validierung und Auswertung liegen in `Goals.Core`.
  """

  alias ElixirLolCode.Goals.Goal

  @doc """
  Ziele eines Spielers, älteste zuerst (`created_at`, dann `id`). Option `archived`:
  `true`/`false` filtert, ohne Option alle.
  """
  @callback list_goals(puuid :: String.t(), opts :: keyword()) :: [Goal.t()]

  @doc "Ein Ziel per ID (`nil`, wenn unbekannt)."
  @callback get_goal(id :: pos_integer()) :: Goal.t() | nil

  @doc "Legt ein Ziel an (`id` wird vergeben, `created_at` bleibt wie übergeben)."
  @callback create_goal(Goal.t()) :: {:ok, Goal.t()} | {:error, term()}

  @doc "Ändert Felder (`target`, `champion_name`, `role`, `archived`, `retroactive`)."
  @callback update_goal(id :: pos_integer(), changes :: map()) ::
              {:ok, Goal.t()} | {:error, :not_found}

  @doc "Löscht ein Ziel (unbekannte IDs: trotzdem `:ok`)."
  @callback delete_goal(id :: pos_integer()) :: :ok

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :goals_store)
end
