defmodule ElixirLolCode.EnemyTeam do
  @moduledoc """
  Imperative Shell für „Gegner-Team auf einen Blick“ im laufenden Spiel.

  - `damage_profiles/0`: echte Schadensprofile je Champion aus ALLEN gespeicherten
    Solo/Duo-Spielen (`MatchStore.participant_damage/1` → `EnemyTeam.Core.damage_profiles/1`).
    Die Abfrage liest das Roh-JSON aller Matches (bei ~800 Matches ca. 1,5 s) und wird
    deshalb in `:persistent_term` gecacht; neu berechnet wird, sobald sich die Anzahl
    gespeicherter Matches (`MatchStore.count_matches/1`, wenige ms) ändert. Darüber gelegt
    werden die Meta-Profile (`Meta.damage_profiles/0`, eigener Cache), siehe
    `EnemyTeam.Core.with_meta/2`.
  - `analyze/2`: Spectator-Spiel (`LiveGame.Game`) plus optional Live-Client-Snapshot →
    `EnemyTeam.Core.analyze/2` mit Champion- und Item-Katalog aus `StaticData`.
  """

  alias ElixirLolCode.EnemyTeam.{Core, Report}
  alias ElixirLolCode.LiveClient.Snapshot
  alias ElixirLolCode.LiveGame.Game
  alias ElixirLolCode.Meta
  alias ElixirLolCode.Ports.MatchStore
  alias ElixirLolCode.StaticData

  @queue_id 420
  @fallback_version "16.24.1"

  @doc "Schadensprofile: Meta, sonst eigene gespeicherte Spiele (siehe Moduldoku)."
  @spec damage_profiles() :: Core.profiles()
  def damage_profiles, do: Core.with_meta(own_damage_profiles(), Meta.damage_profiles())

  defp own_damage_profiles do
    store = MatchStore.impl()
    key = {__MODULE__, store}
    count = store.count_matches(queue_id: @queue_id)

    case :persistent_term.get(key, nil) do
      {^count, profiles} ->
        profiles

      _stale ->
        profiles = Core.damage_profiles(store.participant_damage(queue_id: @queue_id))
        :persistent_term.put(key, {count, profiles})
        profiles
    end
  end

  @doc """
  Analyse des Gegnerteams aus Sicht von `game.me`. `snapshot` (Live Client) nur übergeben,
  wenn er zum Spieler gehört (`LiveClient.belongs_to?/2`), sonst `nil`.
  """
  @spec analyze(Game.t(), Snapshot.t() | nil) :: {:ok, Report.t()} | {:error, :no_player}
  def analyze(game, snapshot \\ nil)

  def analyze(%Game{me: nil}, _snapshot), do: {:error, :no_player}

  def analyze(%Game{teams: teams}, snapshot) do
    version = Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)

    {:ok,
     Core.analyze(%{
       enemies: for(team <- teams, not team.mine?, p <- team.participants, do: p),
       snapshot: snapshot,
       profiles: damage_profiles(),
       champions: StaticData.champions(version),
       items: StaticData.items(version)
     })}
  end

  @doc "Leert den Cache der Schadensprofile (für Tests)."
  @spec clear_cache() :: :ok
  def clear_cache do
    for {{__MODULE__, _store} = key, _} <- :persistent_term.get(),
        do: :persistent_term.erase(key)

    :ok
  end
end
