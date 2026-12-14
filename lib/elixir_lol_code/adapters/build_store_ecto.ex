defmodule ElixirLolCode.Adapters.BuildStoreEcto do
  @moduledoc """
  SQLite-Adapter (Ecto) für `ElixirLolCode.Ports.BuildStore` (Tabelle `player_builds`).
  Das Ecto-Schema ist ein Adapter-Detail; nach außen gehen nur `Builds.PlayerBuild`s.
  """
  @behaviour ElixirLolCode.Ports.BuildStore

  import Ecto.Query

  alias ElixirLolCode.Adapters.BuildStoreEcto.PlayerBuildRow
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.Repo

  # SQLite erlaubt höchstens 32766 Parameter pro Statement (16 Spalten pro Zeile).
  @insert_chunk 500

  @impl true
  def derived_match_ids(puuid) do
    from(b in PlayerBuildRow, where: b.puuid == ^puuid, select: b.match_id)
    |> Repo.all()
    |> MapSet.new()
  end

  @impl true
  def store_builds([]), do: :ok

  def store_builds(builds) when is_list(builds) do
    now = DateTime.utc_now()
    rows = builds |> Enum.uniq_by(&{&1.match_id, &1.puuid}) |> Enum.map(&to_row(&1, now))

    Repo.transact(fn ->
      for chunk <- Enum.chunk_every(rows, @insert_chunk) do
        Repo.insert_all(PlayerBuildRow, chunk,
          on_conflict: {:replace_all_except, [:id, :match_id, :puuid, :inserted_at]},
          conflict_target: [:match_id, :puuid]
        )
      end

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

  @impl true
  def builds(puuid, opts \\ []) do
    query =
      from(b in PlayerBuildRow,
        where: b.puuid == ^puuid,
        order_by: [desc: b.ended_at, desc: b.match_id]
      )

    query =
      case Keyword.get(opts, :champion_name) do
        nil -> query
        champion -> where(query, [b], b.champion_name == ^champion)
      end

    query |> Repo.all() |> Enum.map(&to_build/1)
  end

  defp to_row(%PlayerBuild{} = build, now) do
    build
    |> Map.take(PlayerBuildRow.fields())
    |> Map.merge(%{
      ended_at: to_usec(build.ended_at),
      items: build.items || [],
      item_purchases: build.item_purchases || [],
      summoner_spells: build.summoner_spells || [],
      skill_order: build.skill_order || [],
      inserted_at: now,
      updated_at: now
    })
  end

  defp to_build(%PlayerBuildRow{} = row) do
    fields =
      row
      |> Map.take(PlayerBuildRow.fields())
      |> Map.update!(:ended_at, &to_ms/1)

    struct!(PlayerBuild, fields)
  end

  defp to_usec(nil), do: nil
  defp to_usec(%DateTime{microsecond: {us, _}} = dt), do: %{dt | microsecond: {us, 6}}

  defp to_ms(nil), do: nil
  defp to_ms(%DateTime{} = dt), do: DateTime.truncate(dt, :millisecond)
end
