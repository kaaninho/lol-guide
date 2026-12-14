defmodule ElixirLolCode.Adapters.MatchStoreEcto do
  @moduledoc """
  SQLite-Adapter (Ecto) für `ElixirLolCode.Ports.MatchStore`.

  Tabellen: `matches` (Roh-JSON von Match und Timeline), `player_games` (eine Zeile
  pro Teilnehmer, alle skalaren `PlayerGame`-Felder) und `tracked_players`.
  Die Ecto-Schemas sind ein Adapter-Detail; nach außen gehen nur Domain-Structs.

  Zeitpunkte eines Spiels (`started_at`/`ended_at`) werden in Millisekunden-
  Genauigkeit zurückgegeben (wie sie aus match-v5 kommen).
  """
  @behaviour ElixirLolCode.Ports.MatchStore

  import Ecto.Query

  alias ElixirLolCode.Adapters.MatchStoreEcto.{Match, PlayerGameRow, TrackedPlayerRow}
  alias ElixirLolCode.Matches.{PlayerGame, TrackedPlayer}
  alias ElixirLolCode.Repo

  @default_queue_id 420

  # --- Matches ------------------------------------------------------------

  @impl true
  def raw_matches([]), do: %{}

  def raw_matches(match_ids) when is_list(match_ids) do
    from(m in Match,
      where: m.match_id in ^Enum.uniq(match_ids) and m.raw_match != ^%{},
      select: {m.match_id, m.raw_match}
    )
    |> Repo.all()
    |> Map.new()
  end

  @impl true
  def raw_timelines([]), do: %{}

  def raw_timelines(match_ids) when is_list(match_ids) do
    from(m in Match,
      where: m.match_id in ^Enum.uniq(match_ids),
      select: {m.match_id, m.raw_timeline}
    )
    |> Repo.all()
    # SQLite speichert eine fehlende Timeline als JSON-null → erst nach dem Laden filtern
    |> Enum.reject(fn {_id, timeline} -> timeline in [nil, %{}] end)
    |> Map.new()
  end

  @impl true
  def participant_damage(opts \\ []) do
    queue_id = Keyword.get(opts, :queue_id, @default_queue_id)

    # Teilnehmer direkt in SQLite aus dem JSON lesen (json_each) – deutlich schneller,
    # als alle Roh-Matches nach Elixir zu laden und zu dekodieren.
    from(m in Match,
      join: p in fragment("json_each(?, '$.info.participants')", m.raw_match),
      on: true,
      where: m.queue_id == ^queue_id,
      select: %{
        champion_name: fragment("json_extract(?, '$.championName')", p.value),
        physical: fragment("json_extract(?, '$.physicalDamageDealtToChampions')", p.value),
        magic: fragment("json_extract(?, '$.magicDamageDealtToChampions')", p.value),
        true_damage: fragment("json_extract(?, '$.trueDamageDealtToChampions')", p.value)
      }
    )
    |> Repo.all()
    |> Enum.map(fn row ->
      Map.new(row, fn {key, value} -> {key, damage_value(key, value)} end)
    end)
  end

  defp damage_value(:champion_name, value) when is_binary(value) and value != "", do: value
  defp damage_value(:champion_name, _value), do: nil
  defp damage_value(_key, value) when is_integer(value) and value >= 0, do: value
  defp damage_value(_key, value) when is_float(value) and value >= 0, do: trunc(value)
  defp damage_value(_key, _value), do: nil

  @impl true
  def count_matches(opts \\ []) do
    queue_id = Keyword.get(opts, :queue_id, @default_queue_id)
    Repo.aggregate(from(m in Match, where: m.queue_id == ^queue_id), :count)
  end

  @impl true
  def stored_match_ids([]), do: MapSet.new()

  def stored_match_ids(match_ids) when is_list(match_ids) do
    from(m in Match, where: m.match_id in ^Enum.uniq(match_ids), select: m.match_id)
    |> Repo.all()
    |> MapSet.new()
  end

  @impl true
  def store_match(match_id, raw_match, raw_timeline, player_games) do
    now = DateTime.utc_now()

    Repo.transact(fn ->
      case Repo.insert_all(
             Match,
             [match_row(match_id, raw_match, raw_timeline, player_games, now)],
             on_conflict: :nothing,
             conflict_target: :match_id
           ) do
        # Match existiert bereits → idempotent, nichts ändern.
        {0, _} ->
          {:ok, :ok}

        {1, _} ->
          rows =
            player_games
            |> Enum.with_index()
            |> Enum.map(fn {game, slot} -> player_game_row(match_id, game, slot, now) end)

          Repo.insert_all(PlayerGameRow, rows)
          {:ok, :ok}
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  rescue
    error in [Ecto.ConstraintError, Exqlite.Error, ArgumentError, Ecto.ChangeError] ->
      {:error, error}
  end

  defp match_row(match_id, raw_match, raw_timeline, player_games, now) do
    first = List.first(player_games) || %{}

    %{
      match_id: match_id,
      platform: Map.get(first, :platform),
      queue_id: Map.get(first, :queue_id),
      patch: Map.get(first, :patch),
      started_at: to_usec(Map.get(first, :started_at)),
      ended_at: to_usec(Map.get(first, :ended_at)),
      duration_seconds: Map.get(first, :duration_seconds),
      raw_match: raw_match || %{},
      raw_timeline: raw_timeline,
      inserted_at: now,
      updated_at: now
    }
  end

  defp player_game_row(match_id, %PlayerGame{} = game, slot, now) do
    game
    |> Map.take(PlayerGameRow.scalar_fields())
    |> Map.merge(%{
      match_id: match_id,
      slot: slot,
      started_at: to_usec(game.started_at),
      ended_at: to_usec(game.ended_at),
      damage_share: to_float(game.damage_share),
      kill_participation: to_float(game.kill_participation),
      remake: game.remake == true,
      first_blood: game.first_blood == true,
      dragon_takedowns: game.dragon_takedowns || 0,
      baron_takedowns: game.baron_takedowns || 0,
      herald_takedowns: game.herald_takedowns || 0,
      turret_takedowns: game.turret_takedowns || 0,
      inserted_at: now,
      updated_at: now
    })
  end

  @impl true
  def player_games(puuid, opts \\ []) do
    rows = puuid |> own_games_query(opts) |> Repo.all()
    others = others_by_match(puuid, rows)

    Enum.map(rows, fn row ->
      to_player_game(row, Map.get(others, row.match_id, []))
    end)
  end

  @impl true
  def count_player_games(puuid, opts \\ []) do
    query = own_games_query(puuid, opts)
    Repo.aggregate(subquery(query), :count)
  end

  defp own_games_query(puuid, opts) do
    queue_id = Keyword.get(opts, :queue_id, @default_queue_id)

    query =
      from(g in PlayerGameRow,
        where: g.puuid == ^puuid and g.queue_id == ^queue_id,
        order_by: [desc: g.ended_at, desc: g.match_id]
      )

    query =
      case Keyword.get(opts, :since) do
        nil -> query
        %DateTime{} = since -> where(query, [g], g.ended_at >= ^to_usec(since))
      end

    case Keyword.get(opts, :limit) do
      nil -> query
      limit -> limit(query, ^limit)
    end
  end

  # Eine einzige Abfrage für alle Mitspieler/Gegner der geladenen Matches (kein N+1).
  defp others_by_match(_puuid, []), do: %{}

  defp others_by_match(puuid, rows) do
    match_ids = rows |> Enum.map(& &1.match_id) |> Enum.uniq()

    from(o in PlayerGameRow,
      where: o.match_id in ^match_ids and o.puuid != ^puuid,
      order_by: [asc: o.match_id, asc: o.slot],
      select: %{
        match_id: o.match_id,
        puuid: o.puuid,
        game_name: o.game_name,
        champion_name: o.champion_name,
        team_position: o.team_position,
        team_id: o.team_id
      }
    )
    |> Repo.all()
    |> Enum.group_by(& &1.match_id)
  end

  defp to_player_game(%PlayerGameRow{} = row, others) do
    {allies, enemies} = Enum.split_with(others, &(&1.team_id == row.team_id))

    fields =
      row
      |> Map.take(PlayerGameRow.scalar_fields())
      |> Map.merge(%{
        started_at: to_ms(row.started_at),
        ended_at: to_ms(row.ended_at),
        allies: Enum.map(allies, &teammate/1),
        enemies: Enum.map(enemies, &teammate/1)
      })

    struct!(PlayerGame, fields)
  end

  defp teammate(other), do: Map.take(other, [:puuid, :game_name, :champion_name, :team_position])

  # --- Tracked players ----------------------------------------------------

  @impl true
  def upsert_tracked_player(%TrackedPlayer{} = player) do
    Repo.transact(fn ->
      case Repo.get(TrackedPlayerRow, player.puuid) do
        nil ->
          %TrackedPlayerRow{}
          |> TrackedPlayerRow.changeset(Map.from_struct(player))
          |> Repo.insert()

        existing ->
          existing
          |> TrackedPlayerRow.changeset(Map.from_struct(player), [
            :game_name,
            :tag_line,
            :platform
          ])
          |> Repo.update()
      end
    end)
    |> case do
      {:ok, row} -> {:ok, to_tracked_player(row)}
      {:error, _} = error -> error
    end
  end

  @impl true
  def get_tracked_player(puuid) do
    case Repo.get(TrackedPlayerRow, puuid) do
      nil -> nil
      row -> to_tracked_player(row)
    end
  end

  @impl true
  def find_tracked_player(game_name, tag_line, platform) do
    from(t in TrackedPlayerRow,
      where:
        t.platform == ^platform and
          fragment("lower(?)", t.game_name) == ^String.downcase(game_name) and
          fragment("lower(?)", t.tag_line) == ^String.downcase(tag_line),
      limit: 1
    )
    |> Repo.one()
    |> case do
      nil -> nil
      row -> to_tracked_player(row)
    end
  end

  @impl true
  def list_tracked_players(opts \\ []) do
    query = from(t in TrackedPlayerRow, order_by: t.puuid)

    query =
      case Keyword.fetch(opts, :auto_sync) do
        {:ok, value} -> where(query, [t], t.auto_sync == ^value)
        :error -> query
      end

    query |> Repo.all() |> Enum.map(&to_tracked_player/1)
  end

  @impl true
  def update_tracked_player(puuid, changes) do
    case Repo.get(TrackedPlayerRow, puuid) do
      nil ->
        {:error, :not_found}

      row ->
        allowed = TrackedPlayerRow.fields() -- [:puuid]

        row
        |> TrackedPlayerRow.changeset(Map.new(changes), allowed)
        |> Repo.update()
        |> case do
          {:ok, updated} -> {:ok, to_tracked_player(updated)}
          {:error, _} = error -> error
        end
    end
  end

  defp to_tracked_player(%TrackedPlayerRow{} = row) do
    struct!(TrackedPlayer, Map.take(row, TrackedPlayerRow.fields()))
  end

  # --- Hilfen -------------------------------------------------------------

  defp to_usec(nil), do: nil
  defp to_usec(%DateTime{microsecond: {us, _}} = dt), do: %{dt | microsecond: {us, 6}}

  defp to_ms(nil), do: nil
  defp to_ms(%DateTime{} = dt), do: DateTime.truncate(dt, :millisecond)

  defp to_float(nil), do: nil
  defp to_float(value) when is_number(value), do: value / 1
end
