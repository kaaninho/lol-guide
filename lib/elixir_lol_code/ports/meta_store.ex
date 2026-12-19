defmodule ElixirLolCode.Ports.MetaStore do
  @moduledoc """
  Port für die aggregierten Meta-Daten (Spiele fremder Spieler aus Silber/Gold, vom
  Meta-Crawler geladen). Gespeichert werden nur Summen (`Meta.ChampionStat`,
  `Meta.MatchupStat`, `Meta.BuildStat` je `{patch, tier, …}`) und die IDs der bereits
  gezählten Spiele – keine Rohdaten.

  Adapter: `ElixirLolCode.Adapters.MetaStoreEcto` (SQLite) und
  `ElixirLolCode.Adapters.MetaStoreMemory` (Tests).

  Lese-Optionen (`filter`), alle optional, kombinierbar:
  `patches: [String.t()]`, `tiers: [String.t()]`, `champion: String.t()`,
  `role: String.t()`, `opponent: String.t()`, `kind: Meta.BuildStat.kind()`.
  Ohne Option keine Einschränkung. Ergebnis: rohe Zeilen je `{patch, tier, …}`
  (Summieren übernimmt `Meta.Core`), Reihenfolge unspezifiziert.
  """

  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Increment, MatchupStat}

  @type filter :: keyword()

  @doc """
  Zählt ein ausgewertetes Spiel: addiert alle Zeilen des Increments auf die bestehenden
  Summen und merkt sich `match_id` (mit `patch`/`tier`) – atomar. War die `match_id`
  schon gezählt, ändert sich nichts und es kommt `:duplicate`.
  """
  @callback ingest(Increment.t()) :: :ok | :duplicate | {:error, term()}

  @doc "Welche der übergebenen Match-IDs schon gezählt sind."
  @callback seen_match_ids([String.t()]) :: MapSet.t(String.t())

  @doc "Gezählte Spiele je `{patch, tier}`, z. B. `[%{patch: \"16.24\", tier: \"GOLD\", games: 812}]`."
  @callback patch_summary() :: [%{patch: String.t(), tier: String.t(), games: non_neg_integer()}]

  @callback champion_stats(filter()) :: [ChampionStat.t()]
  @callback matchup_stats(filter()) :: [MatchupStat.t()]
  @callback build_stats(filter()) :: [BuildStat.t()]

  @doc """
  Löscht ALLE Daten der genannten Patches: Champion-, Matchup- und Build-Zeilen sowie die
  gemerkten Match-IDs. Gibt die Zahl der gelöschten Match-IDs zurück. `[]` löscht nichts.
  (Aufräumen alter Patches, `MetaRetention`.)
  """
  @callback delete_patches([String.t()]) :: {:ok, non_neg_integer()} | {:error, term()}

  @doc """
  Speicherbelegung: `db_bytes` = Größe der Datenbankdatei(en) auf der Platte in Bytes
  (SQLite: Datei + `-wal` + `-shm`; ohne Datei, z. B. im Speicher, `0`) und die Zeilenzahl
  je Meta-Tabelle.
  """
  @callback storage() :: %{
              db_bytes: non_neg_integer(),
              rows: %{
                seen_matches: non_neg_integer(),
                champion_stats: non_neg_integer(),
                matchup_stats: non_neg_integer(),
                build_stats: non_neg_integer()
              }
            }

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :meta_store)
end
