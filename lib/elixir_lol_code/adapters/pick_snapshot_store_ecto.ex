defmodule ElixirLolCode.Adapters.PickSnapshotStoreEcto do
  @moduledoc """
  SQLite-Adapter für `ElixirLolCode.Ports.PickSnapshotStore` (Tabelle `pick_snapshots`).
  Vorschlagslisten werden als JSON-Text gespeichert, Arten (`:pool` …) als Text. Nur Übersetzung.
  """
  @behaviour ElixirLolCode.Ports.PickSnapshotStore

  import Ecto.Query

  alias ElixirLolCode.Adapters.PickSnapshotStoreEcto.SnapshotRow
  alias ElixirLolCode.PickFeedback.Snapshot
  alias ElixirLolCode.Repo

  @kinds %{"pool" => :pool, "counter" => :counter, "blind" => :blind}

  @impl true
  def list_snapshots(puuid, opts \\ []) when is_binary(puuid) do
    query = where(SnapshotRow, [s], s.puuid == ^puuid)

    query =
      case Keyword.get(opts, :since) do
        %DateTime{} = since -> where(query, [s], s.locked_at >= ^usec(since))
        nil -> query
      end

    query
    |> order_by([s], asc: s.locked_at, asc: s.id)
    |> Repo.all()
    |> Enum.map(&to_snapshot/1)
  end

  @impl true
  def put_snapshot(%Snapshot{id: nil} = snapshot) do
    now = usec(DateTime.utc_now())
    row = snapshot |> to_row() |> Map.merge(%{inserted_at: now, updated_at: now})

    {1, [saved]} = Repo.insert_all(SnapshotRow, [row], returning: true)
    {:ok, to_snapshot(saved)}
  rescue
    error in [Exqlite.Error, Ecto.ChangeError, ArgumentError] -> {:error, error}
  end

  def put_snapshot(%Snapshot{id: id, puuid: puuid} = snapshot) when is_integer(id) do
    changes = snapshot |> to_row() |> Map.put(:updated_at, usec(DateTime.utc_now()))

    SnapshotRow
    |> where([s], s.id == ^id and s.puuid == ^puuid)
    |> Repo.update_all(set: Map.to_list(changes))
    |> case do
      {1, _} -> {:ok, to_snapshot(Repo.get!(SnapshotRow, id))}
      {0, _} -> {:error, :not_found}
    end
  rescue
    error in [Exqlite.Error, Ecto.ChangeError, ArgumentError] -> {:error, error}
  end

  defp to_row(%Snapshot{} = s) do
    %{
      puuid: s.puuid,
      locked_at: usec(s.locked_at),
      role: s.role,
      opponent: s.opponent,
      champion: s.champion,
      suggestions: Jason.encode!(Enum.map(s.suggestions, &encode_suggestion/1)),
      rank: s.rank,
      score: s.score && s.score / 1,
      kind: s.kind && Atom.to_string(s.kind),
      ban: s.ban,
      ban_suggestions: Jason.encode!(s.ban_suggestions),
      ban_rank: s.ban_rank
    }
  end

  defp to_snapshot(%SnapshotRow{} = row) do
    %Snapshot{
      id: row.id,
      puuid: row.puuid,
      locked_at: row.locked_at,
      role: row.role,
      opponent: row.opponent,
      champion: row.champion,
      suggestions: row.suggestions |> decode() |> Enum.flat_map(&decode_suggestion/1),
      rank: row.rank,
      score: row.score,
      kind: row.kind && Map.get(@kinds, row.kind),
      ban: row.ban,
      ban_suggestions: Enum.filter(decode(row.ban_suggestions), &is_binary/1),
      ban_rank: row.ban_rank
    }
  end

  defp encode_suggestion(%{champion: c, score: score, kind: kind}),
    do: %{"champion" => c, "score" => score, "kind" => Atom.to_string(kind)}

  defp decode_suggestion(%{"champion" => c, "score" => score, "kind" => kind})
       when is_binary(c) and is_number(score) and is_map_key(@kinds, kind),
       do: [%{champion: c, score: score / 1, kind: Map.fetch!(@kinds, kind)}]

  defp decode_suggestion(_entry), do: []

  defp decode(json) do
    case Jason.decode(json || "[]") do
      {:ok, list} when is_list(list) -> list
      _ -> []
    end
  end

  defp usec(%DateTime{microsecond: {us, _}} = dt), do: %{dt | microsecond: {us, 6}}
end
