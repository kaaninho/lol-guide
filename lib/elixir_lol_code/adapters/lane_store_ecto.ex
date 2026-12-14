defmodule ElixirLolCode.Adapters.LaneStoreEcto do
  @moduledoc """
  SQLite-Adapter (Ecto) für `ElixirLolCode.Ports.LaneStore`.

  Tabellen: `lane_details` (eine Zeile pro `{match_id, puuid}`, Minuten/Tode/Kills als
  JSON) und `lane_detail_skips` (übersprungene Spiele). Nach außen gehen nur
  `LaneGame`-Structs; JSON-Schlüssel werden beim Laden wieder zu Atomen.
  """
  @behaviour ElixirLolCode.Ports.LaneStore

  import Ecto.Query

  alias ElixirLolCode.Adapters.LaneStoreEcto.{LaneDetailRow, SkipRow}
  alias ElixirLolCode.LaneDetails.LaneGame
  alias ElixirLolCode.Repo

  @minute_keys ~w(minute gold cs xp gold_diff cs_diff xp_diff)a
  @death_keys ~w(at_ms x y killer_champion participants)a
  @kill_keys ~w(at_ms x y victim_champion)a
  # SQLite erlaubt nur begrenzt viele Parameter pro Statement.
  @insert_chunk 50

  @impl true
  def derived_match_ids(puuid) do
    derived = from(r in LaneDetailRow, where: r.puuid == ^puuid, select: r.match_id)
    skipped = from(s in SkipRow, where: s.puuid == ^puuid, select: s.match_id)

    derived
    |> union(^skipped)
    |> Repo.all()
    |> MapSet.new()
  end

  @impl true
  def store_lane_games(puuid, lane_games, skipped_match_ids) do
    now = DateTime.utc_now()

    Repo.transact(fn ->
      lane_games
      |> Enum.map(&row(&1, now))
      |> insert_chunks(LaneDetailRow, [:match_id, :puuid])

      skipped_match_ids
      |> Enum.uniq()
      |> Enum.map(&%{match_id: &1, puuid: puuid, inserted_at: now})
      |> insert_chunks(SkipRow, [:match_id, :puuid])

      {:ok, :ok}
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  rescue
    error in [Ecto.ConstraintError, Exqlite.Error, ArgumentError, Ecto.ChangeError] ->
      {:error, error}
  end

  defp insert_chunks(rows, schema, conflict_target) do
    rows
    |> Enum.chunk_every(@insert_chunk)
    |> Enum.each(
      &Repo.insert_all(schema, &1, on_conflict: :nothing, conflict_target: conflict_target)
    )
  end

  defp row(%LaneGame{} = game, now) do
    game
    |> Map.from_struct()
    |> Map.update!(:ended_at, &to_usec/1)
    |> Map.merge(%{inserted_at: now, updated_at: now})
  end

  @impl true
  def lane_games(puuid, opts \\ []) do
    query =
      from(r in LaneDetailRow,
        where: r.puuid == ^puuid,
        order_by: [desc: r.ended_at, desc: r.match_id]
      )

    query =
      case Keyword.get(opts, :champion_name) do
        nil -> query
        champion -> where(query, [r], r.champion_name == ^champion)
      end

    query |> Repo.all() |> Enum.map(&to_lane_game/1)
  end

  defp to_lane_game(%LaneDetailRow{} = row) do
    %LaneGame{
      match_id: row.match_id,
      puuid: row.puuid,
      champion_name: row.champion_name,
      opponent_champion_name: row.opponent_champion_name,
      team_position: row.team_position,
      patch: row.patch,
      ended_at: row.ended_at && DateTime.truncate(row.ended_at, :millisecond),
      win: row.win,
      minutes: Enum.map(row.minutes, &atomize(&1, @minute_keys)),
      deaths: Enum.map(row.deaths, &atomize(&1, @death_keys)),
      kills: Enum.map(row.kills, &atomize(&1, @kill_keys))
    }
  end

  defp atomize(map, keys), do: Map.new(keys, &{&1, Map.get(map, Atom.to_string(&1))})

  defp to_usec(nil), do: nil
  defp to_usec(%DateTime{microsecond: {us, _}} = dt), do: %{dt | microsecond: {us, 6}}
end
