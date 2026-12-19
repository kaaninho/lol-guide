defmodule ElixirLolCode.Notes do
  @moduledoc """
  Imperative Shell der persönlichen Matchup-Notizen (Port `NotesStore`, Core `Notes.Core`).

  Notizen gehören einem getrackten Spieler (PUUID) und beziehen sich nur auf Champions
  (eigener Champion und/oder Lane-Gegner-Champion) – nichts über andere Spieler.
  Keine Riot-Anfragen; Champion-Namen aus Data Dragon (gecacht, `Champions`).
  """

  alias ElixirLolCode.{Champions, PostGame}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Notes.{Core, Note}
  alias ElixirLolCode.Ports.{MatchStore, NotesStore}

  @queue_id 420

  @doc "Alle Notizen des Spielers, zuletzt geänderte zuerst."
  @spec list(String.t()) :: [Note.t()]
  def list(puuid) when is_binary(puuid),
    do: puuid |> NotesStore.impl().list_notes() |> Core.sort()

  @doc """
  Prüft und speichert eine Notiz (`attrs` aus dem Formular: `champion`, `opponent`, `text`).
  Gibt es für die Champions schon eine Notiz, wird ihr Text ersetzt.

  Option `replaces: id`: beim Bearbeiten einer vorhandenen Notiz, deren Champions geändert
  wurden, wird die alte Notiz nach dem Speichern gelöscht.
  """
  @spec save(String.t(), map(), keyword()) :: {:ok, Note.t()} | {:error, Core.error() | term()}
  def save(puuid, attrs, opts \\ []) do
    with {:ok, note} <- Core.build(attrs, puuid, DateTime.utc_now(), Champions.names()),
         {:ok, saved} <- NotesStore.impl().put_note(note) do
      case Core.obsolete_id(Keyword.get(opts, :replaces), saved) do
        nil -> :ok
        old -> delete(puuid, old)
      end

      {:ok, saved}
    end
  end

  @doc "Löscht eine Notiz des Spielers."
  @spec delete(String.t(), integer()) :: :ok | {:error, term()}
  def delete(puuid, id) when is_binary(puuid) and is_integer(id),
    do: NotesStore.impl().delete_note(puuid, id)

  @doc "Passende Notizen für ein Matchup aus der Datenbank (siehe `Core.for_matchup/3`)."
  @spec for_matchup(String.t(), String.t() | nil, String.t() | nil) :: [Note.t()]
  def for_matchup(puuid, champion, opponent),
    do: puuid |> NotesStore.impl().list_notes() |> Core.for_matchup(champion, opponent)

  @doc "`%{{champion, opponent} => text}` der Matchup-Notizen des Spielers."
  @spec matchup_index(String.t()) :: %{{String.t(), String.t()} => String.t()}
  def matchup_index(puuid), do: puuid |> NotesStore.impl().list_notes() |> Core.matchup_index()

  @doc """
  Schnellauswahl fürs Formular aus den gespeicherten Solo/Duo-Spielen (siehe
  `Core.quick_picks/2`).
  """
  @spec quick_picks(String.t()) :: %{champions: [String.t()], opponents: [String.t()]}
  def quick_picks(puuid),
    do: puuid |> MatchStore.impl().player_games(queue_id: @queue_id) |> Core.quick_picks()

  @doc "Matchup im Live-Spiel aus Live-Client und Spectator (siehe `Core.live_matchup/2`)."
  defdelegate live_matchup(live, spectator), to: Core

  @doc "Schlüssel der an einer Matchup-Stelle bearbeiteten Notiz (siehe `Core.edit_key/2`)."
  defdelegate edit_key(champion, opponent), to: Core

  @doc "Passende Notizen aus einer schon geladenen Liste (rein, siehe `Core.for_matchup/3`)."
  defdelegate select(notes, champion, opponent), to: Core, as: :for_matchup

  @doc "Notiz mit genau diesem Schlüssel aus einer Liste (siehe `Core.find/3`)."
  defdelegate find(notes, champion, opponent), to: Core

  @doc "Nach Champion filtern (siehe `Core.filter/2`)."
  defdelegate filter(notes, champion), to: Core

  @doc "In Notizen vorkommende Champions (siehe `Core.champions/1`)."
  defdelegate champions(notes), to: Core

  @doc "Art einer Notiz (siehe `Core.kind/1`)."
  defdelegate kind(note), to: Core

  @doc "Überschrift einer Notiz (siehe `Core.title/2`)."
  defdelegate title(note, names), to: Core

  @doc "Höchstlänge des Textes."
  defdelegate max_length(), to: Core

  @doc "Getrackter Spieler zu Riot-ID und Plattform (siehe `PostGame.find_player/2`)."
  @spec find_player(String.t(), String.t()) ::
          {:ok, TrackedPlayer.t()} | {:error, :not_tracked | :invalid_riot_id}
  defdelegate find_player(riot_id, platform), to: PostGame
end
