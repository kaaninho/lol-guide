defmodule ElixirLolCode.Adapters.CrawlStoreEcto do
  @moduledoc """
  SQLite-Adapter (Ecto) für `ElixirLolCode.Ports.CrawlStore` (Tabellen `crawl_players`,
  `crawl_matches`, `crawl_state`). Die Ecto-Schemas sind Adapter-Details; nach außen gehen
  nur `MetaCrawl.Player`/`MetaCrawl.MatchJob` und Maps. Zustandswerte liegen als JSON-Text.
  """
  @behaviour ElixirLolCode.Ports.CrawlStore

  import Ecto.Query

  alias ElixirLolCode.Adapters.CrawlStoreEcto.{MatchRow, PlayerRow, StateRow}
  alias ElixirLolCode.MetaCrawl.{MatchJob, Player}
  alias ElixirLolCode.Repo

  @max_attempts 3
  # SQLite erlaubt höchstens 32766 Parameter pro Statement (≤ 10 Spalten pro Zeile).
  @insert_chunk 1_000
  @statuses %{
    "pending" => :pending,
    "done" => :done,
    "skipped" => :skipped,
    "failed" => :failed
  }

  # -- Spieler -----------------------------------------------------------------

  @impl true
  def upsert_players([]), do: :ok

  def upsert_players(players) when is_list(players) do
    now = DateTime.utc_now()
    rows = players |> Enum.reverse() |> Enum.uniq_by(& &1.puuid) |> Enum.map(&player_row(&1, now))

    for chunk <- Enum.chunk_every(rows, @insert_chunk) do
      Repo.insert_all(PlayerRow, chunk,
        on_conflict: {:replace, [:tier, :division, :updated_at]},
        conflict_target: [:puuid]
      )
    end

    :ok
  end

  @impl true
  def update_player(%Player{} = player) do
    Repo.insert_all(PlayerRow, [player_row(player, DateTime.utc_now())],
      on_conflict: {:replace_all_except, [:puuid, :inserted_at]},
      conflict_target: [:puuid]
    )

    :ok
  end

  @impl true
  def get_player(puuid) do
    case Repo.get(PlayerRow, puuid) do
      nil -> nil
      row -> to_player(row)
    end
  end

  @impl true
  def due_players(%DateTime{} = now, limit) do
    now = to_usec(now)

    from(p in PlayerRow,
      where: is_nil(p.next_crawl_at) or p.next_crawl_at <= ^now,
      # SQLite sortiert NULL bei ASC zuerst.
      order_by: [desc: p.priority, asc: p.next_crawl_at, asc: p.puuid],
      limit: ^limit
    )
    |> Repo.all()
    |> Enum.map(&to_player/1)
  end

  @impl true
  def due_players_in(%DateTime{} = now, first..last//1, limit) do
    now = to_usec(now)

    from(p in PlayerRow,
      where: is_nil(p.next_crawl_at) or p.next_crawl_at <= ^now,
      where: p.priority >= ^first and p.priority <= ^last,
      order_by: [desc: p.priority, asc: p.next_crawl_at, asc: p.puuid],
      limit: ^limit
    )
    |> Repo.all()
    |> Enum.map(&to_player/1)
  end

  # -- Warteschlange -----------------------------------------------------------

  @impl true
  def enqueue_matches([]), do: 0

  def enqueue_matches(jobs) when is_list(jobs) do
    now = DateTime.utc_now()
    rows = jobs |> Enum.uniq_by(& &1.match_id) |> Enum.map(&match_row(&1, now))

    rows
    |> Enum.chunk_every(@insert_chunk)
    |> Enum.reduce(0, fn chunk, total ->
      {count, _} =
        Repo.insert_all(MatchRow, chunk, on_conflict: :nothing, conflict_target: [:match_id])

      total + count
    end)
  end

  @impl true
  def next_matches(limit) do
    from(m in MatchRow,
      where: m.status == "pending",
      order_by: [desc: m.priority, asc: m.id],
      limit: ^limit
    )
    |> Repo.all()
    |> Enum.map(&to_job/1)
  end

  @impl true
  def finish_match(match_id, :failed) do
    from(m in MatchRow,
      where: m.match_id == ^match_id,
      update: [
        set: [
          attempts: fragment("? + 1", m.attempts),
          status:
            fragment(
              "CASE WHEN ? + 1 >= ? THEN 'failed' ELSE 'pending' END",
              m.attempts,
              ^@max_attempts
            ),
          updated_at: ^DateTime.utc_now()
        ]
      ]
    )
    |> Repo.update_all([])

    :ok
  end

  def finish_match(match_id, result) when result in [:done, :skipped] do
    from(m in MatchRow, where: m.match_id == ^match_id)
    |> Repo.update_all(set: [status: Atom.to_string(result), updated_at: DateTime.utc_now()])

    :ok
  end

  @impl true
  def done_since(%DateTime{} = since) do
    since = to_usec(since)

    from(m in MatchRow, where: m.status == "done" and m.updated_at >= ^since)
    |> Repo.aggregate(:count)
  end

  @impl true
  def counts do
    by_status =
      from(m in MatchRow, group_by: m.status, select: {m.status, count(m.id)})
      |> Repo.all()
      |> Map.new()

    %{
      players: Repo.aggregate(PlayerRow, :count),
      pending: Map.get(by_status, "pending", 0),
      done: Map.get(by_status, "done", 0),
      skipped: Map.get(by_status, "skipped", 0),
      failed: Map.get(by_status, "failed", 0)
    }
  end

  @impl true
  def prune_finished(cutoffs) when is_map(cutoffs) do
    Enum.reduce(cutoffs, 0, fn {status, %DateTime{} = cutoff}, total
                               when status in [:done, :skipped, :failed] ->
      status = Atom.to_string(status)
      cutoff = to_usec(cutoff)

      {count, _} =
        from(m in MatchRow, where: m.status == ^status and m.updated_at < ^cutoff)
        |> Repo.delete_all()

      total + count
    end)
  end

  # -- Zustand -----------------------------------------------------------------

  @impl true
  def get_state(key) do
    case Repo.get(StateRow, key) do
      nil -> nil
      %StateRow{value: json} -> Jason.decode!(json)
    end
  end

  @impl true
  def put_state(key, value) when is_binary(key) and is_map(value) do
    now = DateTime.utc_now()

    Repo.insert_all(
      StateRow,
      [%{key: key, value: Jason.encode!(value), inserted_at: now, updated_at: now}],
      on_conflict: {:replace, [:value, :updated_at]},
      conflict_target: [:key]
    )

    :ok
  end

  # -- Übersetzung -------------------------------------------------------------

  defp player_row(%Player{} = player, now) do
    player
    |> Map.take(PlayerRow.fields())
    |> Map.merge(%{
      next_crawl_at: to_usec(player.next_crawl_at),
      last_crawled_at: to_usec(player.last_crawled_at),
      inserted_at: now,
      updated_at: now
    })
  end

  defp to_player(%PlayerRow{} = row), do: struct!(Player, Map.take(row, PlayerRow.fields()))

  defp match_row(%MatchJob{} = job, now) do
    %{
      match_id: job.match_id,
      region: job.region,
      tier: job.tier,
      source_puuid: job.source_puuid,
      priority: job.priority,
      status: "pending",
      attempts: 0,
      inserted_at: now,
      updated_at: now
    }
  end

  defp to_job(%MatchRow{} = row) do
    %MatchJob{
      match_id: row.match_id,
      region: row.region,
      tier: row.tier,
      source_puuid: row.source_puuid,
      priority: row.priority,
      status: Map.fetch!(@statuses, row.status),
      attempts: row.attempts
    }
  end

  defp to_usec(nil), do: nil
  defp to_usec(%DateTime{microsecond: {us, _}} = dt), do: %{dt | microsecond: {us, 6}}
end
