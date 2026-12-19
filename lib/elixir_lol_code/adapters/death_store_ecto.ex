defmodule ElixirLolCode.Adapters.DeathStoreEcto do
  @moduledoc """
  SQLite-Adapter (Ecto) für `ElixirLolCode.Ports.DeathStore`.

  Tabellen: `death_event_games` (ein Vermerk pro `{match_id, puuid}`, `analyzed = false` für
  übersprungene Spiele) und `death_events` (eine Zeile pro Tod). Nach außen gehen nur
  `GameDeaths`/`Death`-Structs.
  """
  @behaviour ElixirLolCode.Ports.DeathStore

  import Ecto.Query

  alias ElixirLolCode.Adapters.DeathStoreEcto.{EventRow, GameRow}
  alias ElixirLolCode.Deaths.{Death, GameDeaths}
  alias ElixirLolCode.Repo

  # SQLite erlaubt nur begrenzt viele Parameter pro Statement (12 Spalten je Tod).
  @insert_chunk 50

  @impl true
  def processed_match_ids(puuid) do
    from(g in GameRow, where: g.puuid == ^puuid, select: g.match_id)
    |> Repo.all()
    |> MapSet.new()
  end

  @impl true
  def store_game_deaths(puuid, game_deaths, skipped_match_ids) do
    now = DateTime.utc_now()

    Repo.transact(fn ->
      # Schon vermerkte Spiele bleiben unverändert (auch ihre Tode).
      known = known_games(game_deaths)
      new_games = Enum.reject(game_deaths, &MapSet.member?(known, {&1.puuid, &1.match_id}))

      new_games
      |> Enum.map(&%{match_id: &1.match_id, puuid: &1.puuid, analyzed: true})
      |> Kernel.++(Enum.map(skipped_match_ids, &%{match_id: &1, puuid: puuid, analyzed: false}))
      |> Enum.uniq_by(&{&1.match_id, &1.puuid})
      |> Enum.map(&Map.put(&1, :inserted_at, now))
      |> insert_chunks(GameRow, [:match_id, :puuid])

      new_games
      |> Enum.flat_map(&event_rows(&1, now))
      |> insert_chunks(EventRow, [:match_id, :puuid, :seq])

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

  # Schon vermerkte `{puuid, match_id}` der übergebenen Spiele.
  defp known_games(game_deaths) do
    game_deaths
    |> Enum.group_by(& &1.puuid, & &1.match_id)
    |> Enum.flat_map(fn {puuid, ids} ->
      Repo.all(
        from(g in GameRow,
          where: g.puuid == ^puuid and g.match_id in ^ids,
          select: {g.puuid, g.match_id}
        )
      )
    end)
    |> MapSet.new()
  end

  defp event_rows(%GameDeaths{} = game, now) do
    game.deaths
    |> Enum.with_index()
    |> Enum.map(fn {%Death{} = death, seq} ->
      death
      |> Map.from_struct()
      |> Map.merge(%{match_id: game.match_id, puuid: game.puuid, seq: seq, inserted_at: now})
    end)
  end

  defp insert_chunks(rows, schema, conflict_target) do
    rows
    |> Enum.chunk_every(@insert_chunk)
    |> Enum.each(
      &Repo.insert_all(schema, &1, on_conflict: :nothing, conflict_target: conflict_target)
    )
  end

  @impl true
  def game_deaths(puuid, opts \\ []) do
    match_ids = Keyword.get(opts, :match_ids)

    games =
      from(g in GameRow, where: g.puuid == ^puuid and g.analyzed, select: g.match_id)
      |> restrict(match_ids)
      |> Repo.all()

    events =
      from(e in EventRow, where: e.puuid == ^puuid, order_by: [asc: e.match_id, asc: e.seq])
      |> restrict(match_ids)
      |> Repo.all()
      |> Enum.group_by(& &1.match_id, &to_death/1)

    games
    |> Enum.sort(:desc)
    |> Enum.map(fn match_id ->
      deaths = events |> Map.get(match_id, []) |> Enum.sort_by(& &1.at_ms)
      %GameDeaths{match_id: match_id, puuid: puuid, deaths: deaths}
    end)
  end

  defp restrict(query, nil), do: query
  defp restrict(query, match_ids), do: where(query, [r], r.match_id in ^match_ids)

  defp to_death(%EventRow{} = row) do
    %Death{
      match_id: row.match_id,
      at_ms: row.at_ms,
      x: row.x,
      y: row.y,
      team_id: row.team_id,
      killer_champion: row.killer_champion,
      enemies: row.enemies,
      allies_nearby: row.allies_nearby,
      traded: row.traded
    }
  end
end

defmodule ElixirLolCode.Adapters.DeathStoreEcto.GameRow do
  @moduledoc false
  # Adapter-Detail: Vermerk, dass ein Spiel für den Spieler bearbeitet wurde.
  use Ecto.Schema

  @primary_key false
  @timestamps_opts [type: :utc_datetime_usec, updated_at: false]

  schema "death_event_games" do
    field :match_id, :string, primary_key: true
    field :puuid, :string, primary_key: true
    field :analyzed, :boolean

    timestamps()
  end
end

defmodule ElixirLolCode.Adapters.DeathStoreEcto.EventRow do
  @moduledoc false
  # Adapter-Detail: ein eigener Tod.
  use Ecto.Schema

  @primary_key false
  @timestamps_opts [type: :utc_datetime_usec, updated_at: false]

  schema "death_events" do
    field :match_id, :string, primary_key: true
    field :puuid, :string, primary_key: true
    field :seq, :integer, primary_key: true
    field :at_ms, :integer
    field :x, :integer
    field :y, :integer
    field :team_id, :integer
    field :killer_champion, :string
    field :enemies, :integer
    field :allies_nearby, :integer
    field :traded, :boolean

    timestamps()
  end
end
