defmodule ElixirLolCode.Adapters.RankHistoryStoreEcto do
  @moduledoc """
  SQLite-Adapter (Ecto) für `ElixirLolCode.Ports.RankHistoryStore`.

  Tabelle `rank_snapshots`; die Queue wird als Riot-`queueType` gespeichert
  (`RANKED_SOLO_5x5`, `RANKED_FLEX_SR`). Zeitpunkte in Mikrosekunden-Genauigkeit.
  """
  @behaviour ElixirLolCode.Ports.RankHistoryStore

  import Ecto.Query

  alias ElixirLolCode.Adapters.RankHistoryStoreEcto.SnapshotRow
  alias ElixirLolCode.RankHistory.Snapshot
  alias ElixirLolCode.Repo

  @impl true
  def record_snapshot(%Snapshot{} = snapshot) do
    %SnapshotRow{
      puuid: snapshot.puuid,
      queue: queue_type(snapshot.queue),
      tier: snapshot.tier,
      rank: snapshot.rank,
      league_points: snapshot.league_points,
      wins: snapshot.wins,
      losses: snapshot.losses,
      recorded_at: to_usec(snapshot.recorded_at)
    }
    |> Repo.insert()
    |> case do
      {:ok, _row} -> :ok
      {:error, reason} -> {:error, reason}
    end
  rescue
    error in [Ecto.ConstraintError, Exqlite.Error, ArgumentError, Ecto.ChangeError] ->
      {:error, error}
  end

  @impl true
  def latest_snapshot(puuid, queue) do
    puuid
    |> base_query(queue)
    |> order_by([s], desc: s.recorded_at, desc: s.id)
    |> limit(1)
    |> Repo.one()
    |> case do
      nil -> nil
      row -> to_snapshot(row)
    end
  end

  @impl true
  def snapshots(puuid, queue, opts \\ []) do
    query =
      case Keyword.get(opts, :since) do
        nil ->
          base_query(puuid, queue)

        %DateTime{} = since ->
          where(base_query(puuid, queue), [s], s.recorded_at >= ^to_usec(since))
      end

    case Keyword.get(opts, :limit) do
      nil ->
        query |> order_by([s], asc: s.recorded_at, asc: s.id) |> Repo.all()

      limit ->
        query
        |> order_by([s], desc: s.recorded_at, desc: s.id)
        |> limit(^limit)
        |> Repo.all()
        |> Enum.reverse()
    end
    |> Enum.map(&to_snapshot/1)
  end

  defp base_query(puuid, queue) do
    queue_type = queue_type(queue)
    from(s in SnapshotRow, where: s.puuid == ^puuid and s.queue == ^queue_type)
  end

  defp to_snapshot(%SnapshotRow{} = row) do
    %Snapshot{
      puuid: row.puuid,
      queue: queue_atom(row.queue),
      tier: row.tier,
      rank: row.rank,
      league_points: row.league_points,
      wins: row.wins,
      losses: row.losses,
      recorded_at: row.recorded_at
    }
  end

  defp queue_type(:solo_duo), do: "RANKED_SOLO_5x5"
  defp queue_type(:flex), do: "RANKED_FLEX_SR"

  defp queue_atom("RANKED_SOLO_5x5"), do: :solo_duo
  defp queue_atom("RANKED_FLEX_SR"), do: :flex

  defp to_usec(%DateTime{microsecond: {us, _}} = dt), do: %{dt | microsecond: {us, 6}}
end
