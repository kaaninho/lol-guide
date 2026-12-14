defmodule ElixirLolCode.EnemyTeamFixtures do
  @moduledoc """
  Testhilfe: speichert synthetische Solo/Duo-Matches mit Schadensfeldern
  (`physical`/`magic`/`trueDamageDealtToChampions`) im konfigurierten `MatchStore`.
  """

  import ElixirLolCode.MatchStoreContract, only: [full_match: 2]

  alias ElixirLolCode.Ports.MatchStore

  @doc """
  Speichert `games` Matches; in jedem bekommen die ersten Teilnehmer der Reihe nach die
  Champions aus `damage` (`[{championName, physical, magic, true}]`, höchstens 10).
  """
  @spec store_damage_matches(
          [{String.t(), integer(), integer(), integer()}],
          pos_integer(),
          String.t()
        ) ::
          :ok
  def store_damage_matches(damage, games, prefix \\ "EUW1_DMG") when length(damage) <= 10 do
    for n <- 1..games do
      {match_id, raw, nil, player_games} = full_match("#{prefix}_#{n}", 1_765_000_000_000 + n)

      raw =
        update_in(raw, ["info", "participants"], fn participants ->
          participants
          |> Enum.with_index()
          |> Enum.map(fn {participant, i} ->
            case Enum.at(damage, i) do
              {champion, physical, magic, true_damage} ->
                Map.merge(participant, %{
                  "championName" => champion,
                  "physicalDamageDealtToChampions" => physical,
                  "magicDamageDealtToChampions" => magic,
                  "trueDamageDealtToChampions" => true_damage
                })

              nil ->
                participant
            end
          end)
        end)

      :ok = MatchStore.impl().store_match(match_id, raw, nil, player_games)
    end

    :ok
  end
end
