defmodule ElixirLolCode.Goals do
  @moduledoc """
  Imperative Shell der Trainingsziele (Core: `Goals.Core`, Port: `Ports.GoalsStore`).

  Ziele anlegen/ändern/archivieren und jedes gespeicherte Solo/Duo-Spiel automatisch dagegen
  prüfen. Lädt nur lokal – Spiele, Roh-Matches und Timelines (`MatchStore`), abgeleitete
  Lane-Phasen (`LaneStore`) – **keine Riot-Anfragen**. Fehlt einem Spiel die Lane-Phase,
  wird sie bei Bedarf aus der Timeline abgeleitet (nicht gespeichert, wie in `PostGame`);
  Roh-Matches/Timelines werden nur geladen, wenn ein Ziel sie braucht.

  - `overview/1` – aktive Ziele mit Fortschritt, archivierte, Champion-Auswahl (Zielseite)
  - `active_progress/1` – Fortschritt der aktiven Ziele (Übersicht-Kachel)
  - `game_results/2` – ein Spiel gegen die aktiven Ziele (Spielauswertung)
  - `create/2`, `update/3`, `archive/2`, `restore/2`, `delete/2`
  """

  alias ElixirLolCode.{Champions, PostGame}
  alias ElixirLolCode.Goals.{Core, Goal, Progress, Result}
  alias ElixirLolCode.LaneDetails.Core, as: LaneCore
  alias ElixirLolCode.Matches.{PlayerGame, TrackedPlayer}
  alias ElixirLolCode.Ports.{GoalsStore, LaneStore, MatchStore}

  @queue_id 420
  @batch_size 25

  @type overview :: %{
          active: [Progress.t()],
          archived: [Goal.t()],
          champions: [{String.t(), String.t()}],
          names: map()
        }

  @doc "Getrackter Spieler zu Riot-ID + Plattform (ohne Riot-Anfrage, wie `PostGame`)."
  @spec find_player(String.t(), String.t()) ::
          {:ok, TrackedPlayer.t()} | {:error, :invalid_riot_id | :not_tracked}
  defdelegate find_player(riot_id, platform), to: PostGame

  @doc "Zieltypen (siehe `Goals.Core.kinds/0`)."
  defdelegate kinds(), to: Core

  @doc "Spezifikation eines Zieltyps (siehe `Goals.Core.kind/1`)."
  defdelegate kind(kind), to: Core

  @doc "Zieltyp aus Formulartext (siehe `Goals.Core.parse_kind/1`)."
  defdelegate parse_kind(text), to: Core

  @doc "Rollen für die Einschränkung."
  defdelegate roles(), to: Core

  @doc "Siehe `Goals.Core.describe/1`."
  defdelegate describe(goal), to: Core

  @doc "Siehe `Goals.Core.restriction/2`."
  defdelegate restriction(goal, names), to: Core

  @doc "Siehe `Goals.Core.format_value/2`."
  defdelegate format_value(kind, value), to: Core

  @doc "Siehe `Goals.Core.format_target/1`."
  defdelegate format_target(goal), to: Core

  @doc "Ziele eines Spielers (Option `archived: true | false`)."
  @spec list(String.t(), keyword()) :: [Goal.t()]
  def list(puuid, opts \\ []), do: store().list_goals(puuid, opts)

  @doc "Legt ein Ziel aus Formular-Parametern an (gilt ab jetzt)."
  @spec create(String.t(), map()) :: {:ok, Goal.t()} | {:error, Core.errors() | term()}
  def create(puuid, params) do
    with {:ok, goal} <- Core.new_goal(params, puuid, DateTime.utc_now()) do
      store().create_goal(goal)
    end
  end

  @doc "Ändert Zielwert, Einschränkung und „rückwirkend“ eines eigenen Ziels."
  @spec update(String.t(), pos_integer(), map()) ::
          {:ok, Goal.t()} | {:error, :not_found | Core.errors()}
  def update(puuid, id, params) do
    with {:ok, goal} <- fetch(puuid, id),
         {:ok, changes} <- Core.changes(goal, params) do
      store().update_goal(id, changes)
    end
  end

  @doc "Archiviert ein Ziel (wird nicht mehr ausgewertet)."
  @spec archive(String.t(), pos_integer()) :: {:ok, Goal.t()} | {:error, :not_found}
  def archive(puuid, id), do: set_archived(puuid, id, true)

  @doc "Holt ein archiviertes Ziel zurück."
  @spec restore(String.t(), pos_integer()) :: {:ok, Goal.t()} | {:error, :not_found}
  def restore(puuid, id), do: set_archived(puuid, id, false)

  @doc "Löscht ein eigenes Ziel."
  @spec delete(String.t(), pos_integer()) :: :ok | {:error, :not_found}
  def delete(puuid, id) do
    with {:ok, _goal} <- fetch(puuid, id), do: store().delete_goal(id)
  end

  @doc "Alles für die Zielseite."
  @spec overview(String.t()) :: overview()
  def overview(puuid) do
    goals = list(puuid)
    games = games(puuid)
    names = Champions.names()

    %{
      active: progress(puuid, Enum.reject(goals, & &1.archived), games),
      archived: Enum.filter(goals, & &1.archived),
      champions: champion_options(games, names),
      names: names
    }
  end

  @doc "Fortschritt der aktiven Ziele (z. B. Quote der letzten 10 Spiele für die Übersicht)."
  @spec active_progress(String.t()) :: [Progress.t()]
  def active_progress(puuid) do
    case list(puuid, archived: false) do
      [] -> []
      goals -> progress(puuid, goals, games(puuid))
    end
  end

  @doc """
  Ein gespeichertes Spiel gegen die aktiven Ziele, die für Champion/Rolle des Spiels gelten
  (unabhängig vom Anlegedatum). Remakes → `[]`.
  """
  @spec game_results(String.t(), String.t()) ::
          {:ok, [{Goal.t(), Result.t()}]} | {:error, :not_found}
  def game_results(puuid, match_id) do
    case Enum.find(games(puuid), &(&1.match_id == match_id)) do
      nil ->
        {:error, :not_found}

      game ->
        goals = puuid |> list(archived: false) |> Enum.filter(&Core.applies?(&1, game))
        facts = facts_by_match(puuid, [game], goals)

        {:ok, Enum.map(goals, &{&1, Core.result(&1, game, Map.fetch!(facts, game.match_id))})}
    end
  end

  # ---------------------------------------------------------------------------

  defp store, do: GoalsStore.impl()

  defp games(puuid), do: MatchStore.impl().player_games(puuid, queue_id: @queue_id)

  defp fetch(puuid, id) do
    case store().get_goal(id) do
      %Goal{puuid: ^puuid} = goal -> {:ok, goal}
      _ -> {:error, :not_found}
    end
  end

  defp set_archived(puuid, id, archived) do
    with {:ok, _goal} <- fetch(puuid, id), do: store().update_goal(id, %{archived: archived})
  end

  defp progress(_puuid, [], _games), do: []

  defp progress(puuid, goals, games) do
    considered = Map.new(goals, &{&1, Core.considered_games(&1, games)})

    relevant =
      considered
      |> Map.values()
      |> Enum.concat()
      |> Enum.map(&elem(&1, 0))
      |> Enum.uniq_by(& &1.match_id)

    facts = facts_by_match(puuid, relevant, goals)

    Enum.map(goals, fn goal ->
      Core.progress(goal, Core.results(goal, Map.fetch!(considered, goal), facts))
    end)
  end

  defp facts_by_match(puuid, games, goals) do
    sources = Core.sources(goals)
    lane = if MapSet.member?(sources, :lane), do: lane_games(puuid, games), else: %{}
    raw = if MapSet.member?(sources, :raw_match), do: raw_matches(games), else: %{}

    Map.new(games, fn %PlayerGame{match_id: id} = game ->
      {id, Core.facts(game, Map.get(lane, id), Map.get(raw, id))}
    end)
  end

  # Gespeicherte Lane-Phasen; noch nicht abgeleitete Spiele einmalig aus der Timeline
  # (übersprungene – ohne Lane-Gegner/Timeline – bleiben ohne).
  defp lane_games(_puuid, []), do: %{}

  defp lane_games(puuid, games) do
    ids = MapSet.new(games, & &1.match_id)
    lane_store = LaneStore.impl()

    stored =
      puuid
      |> lane_store.lane_games([])
      |> Enum.filter(&MapSet.member?(ids, &1.match_id))
      |> Map.new(&{&1.match_id, &1})

    known = lane_store.derived_match_ids(puuid)

    games
    |> Enum.reject(&(Map.has_key?(stored, &1.match_id) or MapSet.member?(known, &1.match_id)))
    |> Enum.filter(&LaneCore.derivable?/1)
    |> Enum.chunk_every(@batch_size)
    |> Enum.reduce(stored, fn batch, acc ->
      timelines = batch |> Enum.map(& &1.match_id) |> MatchStore.impl().raw_timelines()

      Enum.reduce(batch, acc, fn game, acc ->
        case LaneCore.derive(game, Map.get(timelines, game.match_id)) do
          {:ok, lane_game} -> Map.put(acc, game.match_id, lane_game)
          {:skip, _reason} -> acc
        end
      end)
    end)
  end

  defp raw_matches(games) do
    games
    |> Enum.map(& &1.match_id)
    |> Enum.chunk_every(@batch_size)
    |> Enum.reduce(%{}, fn ids, acc -> Map.merge(acc, MatchStore.impl().raw_matches(ids)) end)
  end

  defp champion_options(games, names) do
    games
    |> Enum.reject(&(&1.remake or &1.champion_name in [nil, ""]))
    |> Enum.frequencies_by(& &1.champion_name)
    |> Enum.map(fn {id, _count} -> {id, Map.get(names, id, id)} end)
    |> Enum.sort_by(&elem(&1, 1))
  end
end
