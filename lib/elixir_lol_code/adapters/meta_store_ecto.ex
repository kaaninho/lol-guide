defmodule ElixirLolCode.Adapters.MetaStoreEcto do
  @moduledoc """
  SQLite-Adapter (Ecto) für `ElixirLolCode.Ports.MetaStore`
  (Tabellen `meta_seen_matches`, `meta_champion_stats`, `meta_matchup_stats`,
  `meta_build_stats`).

  `ingest/1` läuft in EINER Transaktion: erst die Match-ID merken (Konflikt → `:duplicate`,
  sonst nichts), dann je Tabelle ein `INSERT … ON CONFLICT (Schlüssel) DO UPDATE SET
  zähler = zähler + excluded.zähler` mit allen Zeilen des Spiels. `kind` steht als String
  in der DB und wird beim Lesen wieder zum Atom.

  `delete_patches/1` löscht in Häppchen (`@delete_chunk` Zeilen je Statement, ohne
  umschließende Transaktion), damit der Crawler zwischendurch schreiben kann; die Match-IDs
  kommen zuletzt dran (bricht es mittendrin ab, löscht der nächste Lauf den Rest).
  `storage/0` misst die Dateien aus `Repo.config()[:database]`.

  Lese-Filter, die eine Tabelle nicht kennt (`opponent` bei Champion-Zeilen, `kind`
  außerhalb der Build-Zeilen), werden ignoriert.
  """
  @behaviour ElixirLolCode.Ports.MetaStore

  import Ecto.Query

  alias ElixirLolCode.Adapters.MetaStoreEcto.{
    BuildStatRow,
    ChampionStatRow,
    MatchupStatRow,
    SeenMatchRow
  }

  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Increment, MatchupStat}
  alias ElixirLolCode.Repo

  # SQLite erlaubt höchstens 32766 Parameter pro Statement.
  @max_params 32_766
  # Für `IN (…)`-Listen beim Lesen.
  @id_chunk 1_000

  # Zeilen je DELETE beim Aufräumen alter Patches.
  @delete_chunk 10_000
  # Reihenfolge beim Löschen: Zähler zuerst, die gemerkten Match-IDs zuletzt.
  @tables [
    build_stats: "meta_build_stats",
    matchup_stats: "meta_matchup_stats",
    champion_stats: "meta_champion_stats",
    seen_matches: "meta_seen_matches"
  ]

  @kinds Map.new(BuildStat.kinds(), &{Atom.to_string(&1), &1})

  @impl true
  def ingest(%Increment{} = increment) do
    Repo.transact(fn ->
      case insert_seen(increment) do
        {1, _} ->
          upsert(ChampionStatRow, Enum.map(increment.champion_stats, &row(&1, ChampionStatRow)))
          upsert(MatchupStatRow, Enum.map(increment.matchups, &row(&1, MatchupStatRow)))
          upsert(BuildStatRow, Enum.map(increment.builds, &row(&1, BuildStatRow)))
          {:ok, :ok}

        {0, _} ->
          {:error, :duplicate}
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, :duplicate} -> :duplicate
      {:error, reason} -> {:error, reason}
    end
  rescue
    error in [Ecto.ConstraintError, Exqlite.Error, ArgumentError, Ecto.ChangeError] ->
      {:error, error}
  end

  defp insert_seen(%Increment{} = increment) do
    Repo.insert_all(
      SeenMatchRow,
      [
        %{
          match_id: increment.match_id,
          patch: increment.patch,
          tier: increment.tier,
          inserted_at: DateTime.utc_now()
        }
      ],
      on_conflict: :nothing,
      conflict_target: [:match_id]
    )
  end

  defp upsert(_schema, []), do: :ok

  defp upsert(schema, rows) do
    columns = length(schema.keys()) + length(schema.counters())

    for chunk <- Enum.chunk_every(rows, div(@max_params, columns)) do
      Repo.insert_all(schema, chunk,
        on_conflict: add_counters(schema),
        conflict_target: schema.keys()
      )
    end

    :ok
  end

  # ON CONFLICT DO UPDATE SET zähler = zähler + excluded.zähler (je Tabelle ausgeschrieben,
  # weil Ecto Feldnamen in `fragment/1` nicht dynamisch erlaubt).
  defp add_counters(ChampionStatRow) do
    from(r in ChampionStatRow,
      update: [
        inc: [
          games: fragment("excluded.games"),
          wins: fragment("excluded.wins"),
          kills: fragment("excluded.kills"),
          deaths: fragment("excluded.deaths"),
          assists: fragment("excluded.assists"),
          physical_share: fragment("excluded.physical_share"),
          magic_share: fragment("excluded.magic_share"),
          true_share: fragment("excluded.true_share")
        ]
      ]
    )
  end

  defp add_counters(MatchupStatRow) do
    from(r in MatchupStatRow,
      update: [
        inc: [
          games: fragment("excluded.games"),
          wins: fragment("excluded.wins"),
          timeline_games_10: fragment("excluded.timeline_games_10"),
          timeline_games_15: fragment("excluded.timeline_games_15"),
          gold_diff_10: fragment("excluded.gold_diff_10"),
          gold_diff_15: fragment("excluded.gold_diff_15"),
          cs_diff_10: fragment("excluded.cs_diff_10"),
          cs_diff_15: fragment("excluded.cs_diff_15"),
          xp_diff_10: fragment("excluded.xp_diff_10"),
          xp_diff_15: fragment("excluded.xp_diff_15")
        ]
      ]
    )
  end

  defp add_counters(BuildStatRow) do
    from(r in BuildStatRow,
      update: [inc: [games: fragment("excluded.games"), wins: fragment("excluded.wins")]]
    )
  end

  defp row(struct, schema) do
    struct
    |> Map.take(schema.keys() ++ schema.counters())
    |> Map.new(fn {field, value} -> {field, to_db(field, value)} end)
  end

  @shares [:physical_share, :magic_share, :true_share]

  defp to_db(:kind, kind), do: Atom.to_string(kind)
  defp to_db(field, value) when field in @shares, do: value / 1
  defp to_db(_field, value), do: value

  @impl true
  def seen_match_ids(ids) when is_list(ids) do
    ids
    |> Enum.uniq()
    |> Enum.chunk_every(@id_chunk)
    |> Enum.flat_map(fn chunk ->
      Repo.all(from(s in SeenMatchRow, where: s.match_id in ^chunk, select: s.match_id))
    end)
    |> MapSet.new()
  end

  @impl true
  def patch_summary do
    from(s in SeenMatchRow,
      group_by: [s.patch, s.tier],
      select: %{patch: s.patch, tier: s.tier, games: count()}
    )
    |> Repo.all()
  end

  @impl true
  def champion_stats(filter \\ []) do
    ChampionStatRow
    |> read(filter)
    |> Enum.map(&to_struct(&1, ChampionStat, ChampionStatRow))
  end

  @impl true
  def matchup_stats(filter \\ []) do
    MatchupStatRow
    |> read(filter)
    |> Enum.map(&to_struct(&1, MatchupStat, MatchupStatRow))
  end

  @impl true
  def build_stats(filter \\ []) do
    BuildStatRow
    |> read(filter)
    |> Enum.map(&to_struct(&1, BuildStat, BuildStatRow))
  end

  defp read(schema, filter) do
    fields = schema.__schema__(:fields)

    filter
    |> Enum.reduce(from(r in schema), fn
      {:patches, patches}, query ->
        where(query, [r], r.patch in ^List.wrap(patches))

      {:tiers, tiers}, query ->
        where(query, [r], r.tier in ^List.wrap(tiers))

      {:kind, kind}, query ->
        filter_eq(query, fields, :kind, to_string(kind))

      {field, value}, query when field in [:champion, :role, :opponent] ->
        filter_eq(query, fields, field, value)

      _other, query ->
        query
    end)
    |> Repo.all()
  end

  defp filter_eq(query, fields, field, value) do
    if field in fields, do: where(query, [r], field(r, ^field) == ^value), else: query
  end

  defp to_struct(row, struct_module, schema) do
    fields =
      row
      |> Map.take(schema.keys() ++ schema.counters())
      |> Map.new(fn
        {:kind, kind} -> {:kind, Map.fetch!(@kinds, kind)}
        other -> other
      end)

    struct!(struct_module, fields)
  end

  @impl true
  def delete_patches([]), do: {:ok, 0}

  def delete_patches(patches) when is_list(patches) do
    patches = Enum.uniq(patches)

    deleted =
      for {name, table} <- @tables, reduce: 0 do
        acc ->
          count = delete_chunked(table, patches, 0)
          if name == :seen_matches, do: count, else: acc
      end

    {:ok, deleted}
  rescue
    error in [Exqlite.Error, DBConnection.ConnectionError] -> {:error, error}
  end

  defp delete_chunked(table, patches, total) do
    placeholders = Enum.map_join(1..length(patches), ", ", fn _ -> "?" end)

    sql =
      "DELETE FROM #{table} WHERE rowid IN " <>
        "(SELECT rowid FROM #{table} WHERE patch IN (#{placeholders}) LIMIT ?)"

    %{num_rows: count} = Repo.query!(sql, patches ++ [@delete_chunk])

    if count < @delete_chunk,
      do: total + count,
      else: delete_chunked(table, patches, total + count)
  end

  @impl true
  def storage do
    rows =
      Map.new(@tables, fn {name, table} ->
        %{rows: [[count]]} = Repo.query!("SELECT count(*) FROM #{table}")
        {name, count}
      end)

    %{db_bytes: db_bytes(Repo.config()[:database]), rows: rows}
  end

  defp db_bytes(path) when is_binary(path) and path != ":memory:" do
    for suffix <- ["", "-wal", "-shm"], reduce: 0 do
      acc ->
        case File.stat(path <> suffix) do
          {:ok, %File.Stat{size: size}} -> acc + size
          {:error, _} -> acc
        end
    end
  end

  defp db_bytes(_path), do: 0
end
