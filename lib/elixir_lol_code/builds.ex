defmodule ElixirLolCode.Builds do
  @moduledoc """
  Imperative Shell der Build-Analyse.

  - `derive_missing/1`: leitet fehlende Builds lazy ab – Spiele aus `MatchStore.player_games/2`
    minus schon abgeleitete (`BuildStore`), Roh-Match + Roh-Timeline in Batches à
    25 Matches, Ableitung in `Builds.Core`, Ergebnis in den `BuildStore`.
  - `champions/1`, `opponents/2`, `analysis/3`: lesen die abgeleiteten Builds und übergeben
    sie mit den statischen Daten (`StaticData`, gecacht) an `Builds.Core`; `analysis/3`
    zusätzlich die Meta-Builds (`Meta.builds/3`, Rolle = eigene Hauptrolle mit dem Champion).

  Datenentscheidungen trifft der Core; hier wird nur orchestriert.
  """

  alias ElixirLolCode.Builds.{Analysis, Core}
  alias ElixirLolCode.Meta
  alias ElixirLolCode.Ports.{BuildStore, MatchStore}
  alias ElixirLolCode.StaticData

  @queue_id 420
  @batch_size 25
  @fallback_version "16.24.1"

  @type static :: %{
          version: String.t(),
          items: map(),
          runes: map(),
          spells: map()
        }

  @doc """
  Leitet die Builds aller gespeicherten Spiele ab, die noch fehlen. Liefert die Anzahl neu
  gespeicherter Builds. Spiele ohne gespeichertes Roh-Match werden übersprungen (und beim
  nächsten Aufruf erneut versucht).
  """
  @spec derive_missing(String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def derive_missing(puuid) do
    games = MatchStore.impl().player_games(puuid, queue_id: @queue_id)
    derived = BuildStore.impl().derived_match_ids(puuid)

    games
    |> Core.missing_games(derived)
    |> Enum.chunk_every(@batch_size)
    |> Enum.reduce_while({:ok, 0}, fn batch, {:ok, count} ->
      case derive_batch(batch) do
        {:ok, stored} -> {:cont, {:ok, count + stored}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp derive_batch(games) do
    ids = Enum.map(games, & &1.match_id)
    store = MatchStore.impl()
    builds = Core.derive_all(games, store.raw_matches(ids), store.raw_timelines(ids))

    case builds do
      [] -> {:ok, 0}
      builds -> with :ok <- BuildStore.impl().store_builds(builds), do: {:ok, length(builds)}
    end
  end

  @doc "Eigene Champions mit abgeleiteten Builds: `[{champion_id, spiele}]`, meistgespielt zuerst."
  @spec champions(String.t()) :: [{String.t(), pos_integer()}]
  def champions(puuid), do: puuid |> builds() |> Core.champions()

  @doc "Lane-Gegner eines eigenen Champions: `[{champion_id, spiele}]`, häufigste zuerst."
  @spec opponents(String.t(), String.t()) :: [{String.t(), pos_integer()}]
  def opponents(puuid, champion) do
    puuid |> builds(champion_name: champion) |> Core.opponents(champion)
  end

  @doc """
  Build-Auswertung eines eigenen Champions (Option `opponent`: nur gegen diesen
  Lane-Gegner) plus die dazu passenden statischen Daten für die Anzeige
  (Data-Dragon-Version aus dem neuesten Patch, Items/Runen/Zauber) und den Meta-Vergleich
  (`meta`, siehe `Builds.Core.meta_sections/2`; `nil` ohne Meta-Daten).
  """
  @spec analysis(String.t(), String.t(), keyword()) ::
          %{analysis: Analysis.t(), static: static(), meta: map() | nil}
  def analysis(puuid, champion, opts \\ []) do
    builds = builds(puuid, champion_name: champion)
    static = static_data(Core.ddragon_version(builds, default_version()))

    analysis =
      Core.analysis(
        builds,
        champion,
        Keyword.merge(opts, items: static.items, runes: static.runes, spells: static.spells)
      )

    meta =
      champion
      |> Meta.builds(Core.main_role(builds, champion), opponent: opts[:opponent])
      |> Core.meta_sections(items: static.items, runes: static.runes, spells: static.spells)

    %{analysis: analysis, static: static, meta: meta}
  end

  defp static_data(version) do
    %{
      version: version,
      items: StaticData.items(version),
      runes: StaticData.runes(version),
      spells: StaticData.summoner_spells(version)
    }
  end

  defp builds(puuid, opts \\ []), do: BuildStore.impl().builds(puuid, opts)

  defp default_version,
    do: Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)
end
