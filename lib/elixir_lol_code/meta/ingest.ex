defmodule ElixirLolCode.Meta.Ingest do
  @moduledoc """
  Imperative Shell: wertet EIN geladenes Spiel (Roh-Match + Timeline, match-v5) für alle
  10 Teilnehmer aus und zählt es in den `MetaStore` (`Ports.MetaStore.ingest/1`).

  Vom Meta-Crawler (`MetaCrawl.Runner`) für jedes geladene Spiel aufgerufen. Die
  Rohdaten werden danach NICHT gespeichert.

  Ablauf: Vorprüfung (`Meta.Extract.Core.check/1`) → Item-Katalog der Data-Dragon-Version
  des Spiels (`StaticData`, gecacht; sonst die konfigurierte `:ddragon_version`) →
  Auswertung (`Meta.Extract.Core.increment/4`) → `MetaStore.impl().ingest/1`.

  Ergebnis:
  - `:ok` – gezählt
  - `:duplicate` – war schon gezählt
  - `{:skipped, reason}` – nicht zählbar (`:wrong_queue`, `:remake`, `:no_patch`,
    `:invalid_match`)
  - `{:error, :no_item_data}` – kein Item-Katalog ladbar (Data Dragon nicht erreichbar);
    nicht gezählt, damit keine Spiele ohne Item-Builds in die Summen eingehen – später
    erneut versuchen
  - `{:error, term}` – Speichern fehlgeschlagen
  """

  alias ElixirLolCode.Meta.Extract.Core
  alias ElixirLolCode.Ports.MetaStore
  alias ElixirLolCode.StaticData

  @fallback_version "16.24.1"

  @spec ingest(raw_match :: map(), raw_timeline :: map() | nil, tier :: String.t()) ::
          :ok | :duplicate | {:skipped, atom()} | {:error, term()}
  def ingest(raw_match, raw_timeline, tier) when is_map(raw_match) do
    with {:ok, _patch} <- Core.check(raw_match),
         {:ok, items} <- items(raw_match),
         {:ok, increment} <- Core.increment(raw_match, raw_timeline, tier, items) do
      MetaStore.impl().ingest(increment)
    end
  end

  defp items(raw_match) do
    fallback = Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)

    case StaticData.items(Core.ddragon_version(raw_match, fallback)) do
      items when map_size(items) > 0 ->
        {:ok, items}

      _ ->
        case StaticData.items(fallback) do
          items when map_size(items) > 0 -> {:ok, items}
          _ -> {:error, :no_item_data}
        end
    end
  end
end
