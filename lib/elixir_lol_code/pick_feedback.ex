defmodule ElixirLolCode.PickFeedback do
  @moduledoc """
  Imperative Shell der Rückmeldung „Wie gut ist der Picker?“ (Core: `PickFeedback.Core`).

  - `track/3` + `record_async/2`: Mitschrift beim eigenen Lock in der Champion-Auswahl
    (Port `PickSnapshotStore`); geschrieben wird in einem eigenen Prozess, damit die
    Champion-Auswahl nie auf die Datenbank wartet
  - `report/1`: Auswertung aller Mitschriften gegen die gespeicherten Solo/Duo-Spiele
  - `game_line/2`: Zeile für die Spielauswertung eines Spiels

  Nur lokal: Mitschriften und Spiele aus SQLite, keine Riot-Anfragen, keine Client-Aktionen.
  """

  require Logger

  alias ElixirLolCode.ChampSelect.Session
  alias ElixirLolCode.Champions
  alias ElixirLolCode.PickFeedback.{Core, Report, Snapshot, Tracker}
  alias ElixirLolCode.Ports.{MatchStore, PickSnapshotStore}

  @queue_id 420

  @doc "Startzustand der Mitschrift für eine Champion-Auswahl."
  @spec tracker() :: Tracker.t()
  def tracker, do: %Tracker{}

  @doc """
  Nächster Mitschrift-Zustand (`Core.track/3`); ist der eigene Pick gerade gelockt, wird die
  Mitschrift für `puuid` asynchron gespeichert (genau einmal je Tracker).
  """
  @spec track(Tracker.t(), Session.t(), map() | nil, String.t()) :: Tracker.t()
  def track(%Tracker{} = tracker, %Session{} = session, advice, puuid) do
    case Core.track(tracker, session, advice) do
      {tracker, nil} ->
        tracker

      {tracker, %Snapshot{} = snapshot} ->
        record_async(puuid, snapshot)
        tracker
    end
  end

  @doc "Speichert die Mitschrift in einem eigenen Prozess (siehe `record/3`)."
  @spec record_async(String.t(), Snapshot.t()) :: :ok
  def record_async(puuid, %Snapshot{} = snapshot) do
    {:ok, _pid} = Task.start(fn -> record(puuid, snapshot) end)
    :ok
  end

  @doc """
  Speichert die Mitschrift mit `locked_at = now`. Gab es in den letzten Minuten schon eine
  (dieselbe oder eine abgebrochene Auswahl, `Core.replaces/2`), wird sie ersetzt.
  """
  @spec record(String.t(), Snapshot.t(), DateTime.t()) :: {:ok, Snapshot.t()} | {:error, term()}
  def record(puuid, %Snapshot{} = snapshot, now \\ DateTime.utc_now()) do
    store = PickSnapshotStore.impl()
    recent = store.list_snapshots(puuid, since: DateTime.add(now, -3600, :second))

    id =
      case Core.replaces(recent, now) do
        %Snapshot{id: id} -> id
        nil -> nil
      end

    result = store.put_snapshot(%{snapshot | id: id, puuid: puuid, locked_at: now})

    with {:error, reason} <- result do
      Logger.warning("Pick-Mitschrift nicht gespeichert: #{inspect(reason)}")
      result
    end
  rescue
    exception ->
      Logger.warning("Pick-Mitschrift nicht gespeichert: #{Exception.message(exception)}")
      {:error, {:exception, Exception.message(exception)}}
  end

  @doc "Auswertung „Wie gut ist der Picker?“ für den Spieler `puuid`."
  @spec report(String.t()) :: Report.t()
  def report(puuid) do
    snapshots = PickSnapshotStore.impl().list_snapshots(puuid, [])
    Core.evaluate(snapshots, pairs(puuid, snapshots))
  end

  @doc """
  Zeile für die Spielauswertung: `%{followed?, text, ban}` oder `nil`, wenn zu dem Spiel
  keine Mitschrift gehört.
  """
  @spec game_line(String.t(), String.t()) ::
          %{followed?: boolean(), text: String.t(), ban: String.t() | nil} | nil
  def game_line(puuid, match_id) do
    case PickSnapshotStore.impl().list_snapshots(puuid, []) do
      [] -> nil
      snapshots -> puuid |> pairs(snapshots) |> Core.game_line(match_id, Champions.names())
    end
  end

  defp pairs(_puuid, []), do: []

  defp pairs(puuid, snapshots) do
    games = MatchStore.impl().player_games(puuid, queue_id: @queue_id)
    Core.match(snapshots, games)
  end
end
