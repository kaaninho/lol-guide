defmodule ElixirLolCode.ItemAdvice do
  @moduledoc """
  Imperative Shell für „Was kaufe ich als Nächstes?“ im laufenden Spiel.

  - `prepare/1`: leitet fehlende Builds aus den gespeicherten Spielen ab
    (`Builds.derive_missing/1`, lokal, ohne Riot-Aufruf) – einmal pro Seitenaufruf.
  - `advise/2`: eigene Builds des aktuellen Champions aus dem `BuildStore`, Items und
    Champion-Profile aus `StaticData` (Version aus dem neuesten eigenen Patch) und echte
    Schadensprofile aus `EnemyTeam.damage_profiles/0` und Meta-Builds des Champions
    (`Meta.builds/3`, Rolle/Lane-Gegner laut Live-Client) → `ItemAdvice.Core.advise/2`.
  """

  alias ElixirLolCode.Builds
  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.EnemyTeam
  alias ElixirLolCode.ItemAdvice.{Advice, Core}
  alias ElixirLolCode.LiveClient.Snapshot
  alias ElixirLolCode.Meta
  alias ElixirLolCode.Ports.BuildStore
  alias ElixirLolCode.StaticData

  @fallback_version "16.24.1"

  @spec prepare(String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def prepare(puuid), do: Builds.derive_missing(puuid)

  @spec advise(String.t(), Snapshot.t()) :: {:ok, Advice.t()} | {:error, :no_player}
  def advise(puuid, %Snapshot{me: nil}) when is_binary(puuid), do: {:error, :no_player}

  def advise(puuid, %Snapshot{me: me} = snapshot) do
    builds =
      if me.champion_id,
        do: BuildStore.impl().builds(puuid, champion_name: me.champion_id),
        else: []

    version = BuildsCore.ddragon_version(builds, default_version())
    {role, opponent} = Core.lane(snapshot)

    Core.advise(%{
      snapshot: snapshot,
      builds: builds,
      items: StaticData.items(version),
      champions: StaticData.champions(version),
      damage_profiles: EnemyTeam.damage_profiles(),
      meta_builds: Meta.builds(me.champion_id, role, opponent: opponent),
      version: version
    })
  end

  defp default_version,
    do: Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)
end
