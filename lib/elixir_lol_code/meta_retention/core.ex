defmodule ElixirLolCode.MetaRetention.Core do
  @moduledoc """
  Functional Core der Bereinigung alter Meta-Daten (rein, ohne IO).

  Regeln:
  - **Patches:** behalten werden die `keep_patches` numerisch neuesten Patches
    (`Meta.Core.sort_patches/1`, mindestens einer), alle älteren werden gelöscht.
  - **Warteschlange:** `:done` nach `finished_jobs_days` Tagen (die Duplikaterkennung
    gezählter Spiele läuft über die gemerkten Match-IDs des `MetaStore`). `:skipped` und
    `:failed` stehen NICHT im `MetaStore` – sie werden erst gelöscht, wenn sie älter als das
    Suchfenster des Planers sind (14 Tage, hier 15 Tage), sonst würde der Planer
    dieselben Spiele erneut einreihen und laden.
  """

  alias ElixirLolCode.Meta.Core, as: MetaCore
  alias ElixirLolCode.MetaRetention.{Run, Storage}

  # Planer sucht Spiele der letzten 14 Tage (`MetaCrawl.Planner`, `@days_back`) + 1 Tag Puffer.
  @not_in_store_days 15

  @defaults [keep_patches: 2, finished_jobs_days: 7]

  @doc "Standardwerte der Konfiguration `:meta_retention`."
  @spec defaults() :: keyword()
  def defaults, do: @defaults

  @doc """
  Welche Patches gelöscht werden: alle außer den `keep` neuesten (mindestens einer bleibt).

      iex> patches_to_delete(["16.9", "16.10", "16.8", "16.10"], 2)
      ["16.8"]
  """
  @spec patches_to_delete([String.t()], integer()) :: [String.t()]
  def patches_to_delete(patches, keep) when is_integer(keep) do
    patches |> MetaCore.sort_patches() |> Enum.drop(max(keep, 1))
  end

  @doc """
  Stichtage je Status für `CrawlStore.prune_finished/1`: `:done` nach `finished_jobs_days`,
  `:skipped`/`:failed` frühestens nach #{@not_in_store_days} Tagen.
  """
  @spec job_cutoffs(DateTime.t(), non_neg_integer()) :: %{atom() => DateTime.t()}
  def job_cutoffs(%DateTime{} = now, finished_jobs_days) when finished_jobs_days >= 0 do
    other_days = max(finished_jobs_days, @not_in_store_days)

    %{
      done: DateTime.add(now, -finished_jobs_days * 86_400, :second),
      skipped: DateTime.add(now, -other_days * 86_400, :second),
      failed: DateTime.add(now, -other_days * 86_400, :second)
    }
  end

  @doc "Ergebnis einer Bereinigung."
  @spec run(DateTime.t(), [String.t()], non_neg_integer(), non_neg_integer()) :: Run.t()
  def run(%DateTime{} = at, deleted_patches, deleted_matches, deleted_jobs) do
    %Run{
      at: at,
      deleted_patches: MetaCore.sort_patches(deleted_patches),
      deleted_matches: deleted_matches,
      deleted_jobs: deleted_jobs
    }
  end

  @doc "Run → JSON-fähige Map (String-Schlüssel) für `CrawlStore.put_state/2`."
  @spec encode_run(Run.t()) :: map()
  def encode_run(%Run{} = run) do
    %{
      "at" => DateTime.to_iso8601(run.at),
      "deleted_patches" => run.deleted_patches,
      "deleted_matches" => run.deleted_matches,
      "deleted_jobs" => run.deleted_jobs
    }
  end

  @doc "Gespeicherte Map → Run; `nil` bei fehlendem oder unlesbarem Wert."
  @spec decode_run(map() | nil) :: Run.t() | nil
  def decode_run(%{"at" => at} = value) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, at, _offset} ->
        %Run{
          at: at,
          deleted_patches: list(value["deleted_patches"]),
          deleted_matches: count(value["deleted_matches"]),
          deleted_jobs: count(value["deleted_jobs"])
        }

      {:error, _} ->
        nil
    end
  end

  def decode_run(_value), do: nil

  @doc """
  Speicherbelegung aus `MetaStore.storage/0`, `MetaStore.patch_summary/0`,
  `CrawlStore.counts/0` und der letzten Bereinigung.
  """
  @spec storage(map(), [map()], map(), Run.t() | nil, pos_integer()) :: Storage.t()
  def storage(store, summary, crawl_counts, last_run, keep_patches) do
    jobs =
      crawl_counts
      |> Map.take([:pending, :done, :skipped, :failed])
      |> Map.values()
      |> Enum.sum()

    %Storage{
      db_bytes: store.db_bytes,
      patches: summary |> Enum.map(& &1.patch) |> MetaCore.sort_patches(),
      games: summary |> Enum.map(& &1.games) |> Enum.sum(),
      rows: Map.put(store.rows, :crawl_jobs, jobs),
      last_run: last_run,
      keep_patches: max(keep_patches, 1)
    }
  end

  defp list(value) when is_list(value), do: Enum.filter(value, &is_binary/1)
  defp list(_value), do: []

  defp count(value) when is_integer(value) and value >= 0, do: value
  defp count(_value), do: 0
end
