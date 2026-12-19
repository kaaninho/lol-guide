defmodule ElixirLolCode.PatchDiff do
  @moduledoc """
  Imperative Shell „Was der Patch für deine Champions geändert hat“: liest die Meta-Zeilen
  der beiden jüngsten Patches aus dem `MetaStore` und lässt `PatchDiff.Core` vergleichen.

  - `champion/2` – aktueller Patch vs. Vorpatch für einen Champion in einer Rolle
    (Winrate, Pick-Rate, KDA, Build- und Matchup-Verschiebungen)
  - `detail/2` – `champion/2` plus Hinweis „neuer Patch“ (Meta-Champion-Seite)
  - `for_player/1` – dasselbe für die meistgespielten Champions eines Spielers (wie
    „Deine Champions im Patch“ auf der Übersicht, `Dashboard.Core.top_champions/2`)

  Keine Riot-Anfragen. Ergebnisse je Champion/Rolle liegen wie bei `ElixirLolCode.Meta`
  `:meta_cache_ttl_ms` (Default 5 Minuten) in `Meta.Cache`; `Meta.clear_cache/0` leert sie
  mit. Lesefehler werden geloggt und wie „keine Daten“ behandelt.
  """

  require Logger

  alias ElixirLolCode.Champions
  alias ElixirLolCode.Dashboard.Core, as: DashboardCore
  alias ElixirLolCode.Meta.Cache
  alias ElixirLolCode.Meta.Read.Core, as: ReadCore
  alias ElixirLolCode.PatchDiff.{ChampionDiff, Core, Overview}
  alias ElixirLolCode.Ports.{MatchStore, MetaStore}

  @queue_id 420
  @default_ttl_ms :timer.minutes(5)

  @doc """
  Vergleich aktueller Patch vs. Vorpatch für `champion` in `role` (`nil` = meistgespielte
  Rolle in den beiden Patches). `nil` ohne Meta-Daten des Champions.
  """
  @spec champion(String.t() | nil, String.t() | nil) :: ChampionDiff.t() | nil
  def champion(champion, role \\ nil)

  def champion(champion, role) when is_binary(champion) and champion != "" do
    role = if role in [nil, ""], do: nil, else: role

    cached({:champion, String.downcase(champion), role}, fn ->
      load(summary(), champion, role)
    end)
  end

  def champion(_champion, _role), do: nil

  @doc """
  Patch-Vergleich für die meistgespielten Mid/Top-Champions des Spielers (`puuid`), je in
  seiner meistgespielten Rolle. Champions ohne Meta-Daten fehlen.
  """
  @spec for_player(String.t()) :: Overview.t()
  def for_player(puuid) when is_binary(puuid) do
    rows =
      puuid
      |> MatchStore.impl().player_games(queue_id: @queue_id)
      |> DashboardCore.top_champions()

    diffs = Enum.map(rows, &champion(&1.champion, &1.role))

    Core.overview(summary(), diffs, Champions.names())
  end

  @doc """
  Für die Meta-Champion-Seite: `champion/2` plus `new_patch?` (aktueller Patch hat noch
  wenige gezählte Spiele, `PatchDiff.Core.new_patch?/1`).
  """
  @spec detail(String.t() | nil, String.t() | nil) :: %{
          diff: ChampionDiff.t() | nil,
          new_patch?: boolean()
        }
  def detail(champion, role) do
    %{diff: champion(champion, role), new_patch?: Core.new_patch?(summary())}
  end

  # -- intern ---------------------------------------------------------------

  defp load(summary, champion, role) do
    case ReadCore.query_patches(summary) do
      [] ->
        nil

      patches ->
        base = [tiers: ReadCore.tiers(), patches: patches]
        ids = ReadCore.store_ids(champion)

        champion_rows =
          Enum.flat_map(ids, fn id ->
            read([], fn -> store().champion_stats([{:champion, id} | base]) end)
          end)

        case Core.role(champion_rows, champion, role) do
          nil ->
            nil

          role ->
            filters = for id <- ids, do: [{:champion, id}, {:role, role} | base]

            matchup_rows =
              Enum.flat_map(filters, fn f -> read([], fn -> store().matchup_stats(f) end) end)

            build_rows =
              Enum.flat_map(filters, fn f ->
                read([], fn -> store().build_stats([{:opponent, ""} | f]) end)
              end)

            Core.champion(summary, champion, role, champion_rows, matchup_rows, build_rows)
        end
    end
  end

  defp summary, do: cached(:summary, fn -> read([], fn -> store().patch_summary() end) end)

  defp store, do: MetaStore.impl()

  defp cached(key, fun) do
    ttl = Application.get_env(:elixir_lol_code, :meta_cache_ttl_ms, @default_ttl_ms)
    Cache.fetch({__MODULE__, store(), key}, ttl, fun)
  end

  defp read(default, fun) do
    fun.()
  rescue
    error ->
      Logger.warning("PatchDiff: reading the meta store failed: #{Exception.message(error)}")
      default
  end
end
