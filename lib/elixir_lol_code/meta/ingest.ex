defmodule ElixirLolCode.Meta.Ingest do
  @moduledoc """
  Imperative Shell: wertet EIN geladenes Spiel (Roh-Match + Timeline, match-v5) für alle
  10 Teilnehmer aus und zählt es in den `MetaStore` (`Ports.MetaStore.ingest/1`).

  Vom Meta-Crawler (`MetaCrawl.Runner`) für jedes geladene Spiel aufgerufen. Die
  Rohdaten werden danach NICHT gespeichert.

  Ergebnis:
  - `:ok` – gezählt
  - `:duplicate` – war schon gezählt
  - `{:skipped, reason}` – nicht zählbar (z. B. `:wrong_queue`, `:remake`, `:no_patch`)
  - `{:error, term}` – Speichern fehlgeschlagen

  FUNDAMENT-PLATZHALTER: Die Auswertung (`Meta.Extract.Core` o. ä.) folgt; bis dahin
  wird nichts gezählt.
  """

  @spec ingest(raw_match :: map(), raw_timeline :: map() | nil, tier :: String.t()) ::
          :ok | :duplicate | {:skipped, atom()} | {:error, term()}
  def ingest(raw_match, _raw_timeline, _tier) when is_map(raw_match),
    do: {:skipped, :not_implemented}
end
