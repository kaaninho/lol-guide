defmodule ElixirLolCode.Ports.MatchStore do
  @moduledoc """
  Port zur Match-Historie (Persistenz). Adapter: `ElixirLolCode.Adapters.MatchStoreEcto`
  (SQLite via Ecto) und `ElixirLolCode.Adapters.MatchStoreMemory` (Tests).

  Alle Funktionen sind idempotent, wo es Sinn ergibt (`store_match` ersetzt nichts,
  wenn das Match schon existiert, und liefert trotzdem `:ok`).
  """

  alias ElixirLolCode.Matches.{PlayerGame, TrackedPlayer}

  @doc """
  Gespeichertes Roh-JSON (match-v5) zu den übergebenen IDs; unbekannte IDs fehlen in der Map.
  Spart Riot-Aufrufe für Matches, die schon in der Datenbank liegen.
  """
  @callback raw_matches([String.t()]) :: %{optional(String.t()) => map()}

  @doc """
  Gespeicherte Timeline-Roh-JSONs zu den übergebenen Match-IDs (`%{match_id => raw_timeline}`).
  Matches ohne Timeline oder unbekannte IDs fehlen in der Map. Timelines sind groß:
  nur in Batches (z. B. ≤ 50 IDs) abfragen.
  """
  @callback raw_timelines([String.t()]) :: %{optional(String.t()) => map()}

  @typedoc """
  Schaden eines Teilnehmers an Champions laut gespeichertem Roh-Match (match-v5,
  `championName`, `physical`/`magic`/`trueDamageDealtToChampions`). Fehlende Felder → `nil`.
  """
  @type participant_damage :: %{
          champion_name: String.t() | nil,
          physical: non_neg_integer() | nil,
          magic: non_neg_integer() | nil,
          true_damage: non_neg_integer() | nil
        }

  @doc """
  Schaden an Champions je Teilnehmer aus ALLEN gespeicherten Roh-Matches (alle 10 Teilnehmer,
  Spieler egal); Matches ohne Roh-JSON fehlen. Option `queue_id` (Default 420).
  """
  @callback participant_damage(opts :: keyword()) :: [participant_damage()]

  @doc "Anzahl gespeicherter Matches (alle Spieler). Option `queue_id` (Default 420)."
  @callback count_matches(opts :: keyword()) :: non_neg_integer()

  @doc "Welche der übergebenen Match-IDs sind bereits gespeichert?"
  @callback stored_match_ids([String.t()]) :: MapSet.t(String.t())

  @doc "Speichert ein Match (Roh-JSON + Timeline-Roh-JSON + alle 10 PlayerGames)."
  @callback store_match(
              match_id :: String.t(),
              raw_match :: map(),
              raw_timeline :: map() | nil,
              player_games :: [PlayerGame.t()]
            ) :: :ok | {:error, term()}

  @doc """
  Alle gespeicherten Spiele eines Spielers, `allies`/`enemies` gefüllt,
  nach `ended_at` absteigend. Optionen: `queue_id` (Default 420), `limit`, `since` (DateTime).
  """
  @callback player_games(puuid :: String.t(), opts :: keyword()) :: [PlayerGame.t()]

  @doc "Anzahl gespeicherter Spiele eines Spielers (Option `queue_id`, Default 420)."
  @callback count_player_games(puuid :: String.t(), opts :: keyword()) :: non_neg_integer()

  @doc "Legt an oder aktualisiert Name/Tag/Plattform; behält Sync-Felder bestehender Einträge."
  @callback upsert_tracked_player(TrackedPlayer.t()) :: {:ok, TrackedPlayer.t()}

  @callback get_tracked_player(puuid :: String.t()) :: TrackedPlayer.t() | nil

  @doc """
  Getrackter Spieler zu Riot-ID und Plattform. Name und Tag ohne Beachtung der
  Groß-/Kleinschreibung (Riot-IDs sind case-insensitive; im Ecto-Adapter nur für ASCII).
  """
  @callback find_tracked_player(
              game_name :: String.t(),
              tag_line :: String.t(),
              platform :: String.t()
            ) ::
              TrackedPlayer.t() | nil

  @doc "Optionen: `auto_sync: true` filtert auf Spieler mit aktivem Auto-Sync."
  @callback list_tracked_players(opts :: keyword()) :: [TrackedPlayer.t()]

  @doc "Ändert einzelne Felder (z. B. auto_sync, backfilled_count, last_synced_at)."
  @callback update_tracked_player(puuid :: String.t(), changes :: map()) ::
              {:ok, TrackedPlayer.t()} | {:error, :not_found}

  @doc "Der konfigurierte Adapter."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :match_store)
end
