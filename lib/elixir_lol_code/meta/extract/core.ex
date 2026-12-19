defmodule ElixirLolCode.Meta.Extract.Core do
  @moduledoc """
  Functional Core der Meta-Auswertung: EIN Solo/Duo-Spiel (Roh-Match + optionale
  Roh-Timeline, match-v5) → `Meta.Increment` für ALLE Teilnehmer.

  Baut auf den vorhandenen Ableitungen auf, statt sie zu wiederholen:
  - `Matches.Core.to_player_games/3`: je Teilnehmer Sieg, K/D/A, Lane-Gegner (gleiche
    `teamPosition`, gegnerisches Team) und Gold/CS/XP-Diffs bei Minute 10/15
  - `Builds.Core.derive/3`, `finished_items/2`, `skill_max_order/1`: Kaufreihenfolge,
    fertige Items, Keystone, Beschwörerzauber, Skill-Reihenfolge
  - `EnemyTeam.Core.damage_profiles/1`: Schadensanteile körperlich/magisch/echt

  Gezählt wird nur Ranked Solo/Duo (Queue #{420}) ohne Remakes mit lesbarem Patch.
  Teilnehmer ohne gültige `teamPosition` fehlen in allen Zeilen. Zeilen-Schlüssel sind
  innerhalb eines Increments eindeutig (Champions sind je Spiel eindeutig).
  """

  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.EnemyTeam.Core, as: EnemyTeamCore
  alias ElixirLolCode.Matches.Core, as: MatchesCore
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Meta.Core, as: MetaCore
  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Increment, MatchupStat}

  @queue_id 420
  @roles ~w(TOP JUNGLE MIDDLE BOTTOM UTILITY)
  @core_size 3

  @type skip_reason :: :invalid_match | :wrong_queue | :no_patch | :remake

  @doc "Gültige Rollen (`teamPosition`)."
  @spec roles() :: [String.t()]
  def roles, do: @roles

  @doc """
  Vorprüfung ohne Auswertung: `{:ok, patch}` für ein zählbares Spiel (Queue #{@queue_id},
  lesbarer Patch, kein Remake), sonst `{:skipped, reason}`. Gleiche Regeln wie
  `increment/4`; die Shell lädt erst danach die statischen Daten.
  """
  @spec check(term()) :: {:ok, String.t()} | {:skipped, skip_reason()}
  def check(%{"info" => %{} = info}) do
    participants = Map.get(info, "participants")

    cond do
      not is_list(participants) -> {:skipped, :invalid_match}
      Map.get(info, "queueId") != @queue_id -> {:skipped, :wrong_queue}
      is_nil(MetaCore.patch_key(Map.get(info, "gameVersion"))) -> {:skipped, :no_patch}
      Enum.any?(participants, &remake?/1) -> {:skipped, :remake}
      true -> {:ok, MetaCore.patch_key(Map.get(info, "gameVersion"))}
    end
  end

  def check(_raw_match), do: {:skipped, :invalid_match}

  # Gleiche Regel wie Matches.Core/Builds.Core: gameEndedInEarlySurrender eines Teilnehmers.
  defp remake?(%{"gameEndedInEarlySurrender" => true}), do: true
  defp remake?(_participant), do: false

  @doc """
  Data-Dragon-Version für die Item-Daten des Spiels (`"16.24"` → `"16.24.1"`, wie
  `Builds.Core.ddragon_version/2`); ohne lesbaren Patch `fallback`.
  """
  @spec ddragon_version(term(), String.t()) :: String.t()
  def ddragon_version(%{"info" => %{"gameVersion" => version}}, fallback) do
    case MetaCore.patch_key(version) do
      nil -> fallback
      patch -> patch <> ".1"
    end
  end

  def ddragon_version(_raw_match, fallback), do: fallback

  @doc """
  Wertet ein Spiel aus. `items` ist der Item-Katalog (`StaticData.Core.items_from_item_json/1`,
  `%{id => %{finished: boolean}}`) für „fertiges Item“. Ohne Timeline gibt es keine
  Diffs (`timeline_games_*` 0) und keine Item-/Skill-Zeilen, nur Keystone und Zauber.
  """
  @spec increment(term(), map() | nil, String.t(), map()) ::
          {:ok, Increment.t()} | {:skipped, skip_reason()}
  def increment(raw_match, raw_timeline, tier, items) do
    raw_timeline = if is_map(raw_timeline), do: raw_timeline

    with {:ok, patch} <- check(raw_match),
         {:ok, games} <- player_games(raw_match, raw_timeline),
         [%PlayerGame{match_id: match_id} | _] when match_id != "" <- games do
      games =
        games
        |> Enum.filter(&(&1.team_position in @roles and &1.champion_name != ""))
        |> mutual_opponents()

      shares = damage_shares(raw_match)

      {:ok,
       %Increment{
         match_id: match_id,
         patch: patch,
         tier: tier,
         champion_stats: Enum.map(games, &champion_stat(&1, patch, tier, shares)),
         matchups: for(game <- games, row = matchup(game, patch, tier), do: row),
         builds: Enum.flat_map(games, &builds(&1, raw_match, raw_timeline, patch, tier, items))
       }}
    else
      {:skipped, _reason} = skipped -> skipped
      _ -> {:skipped, :invalid_match}
    end
  end

  defp player_games(raw_match, raw_timeline) do
    case MatchesCore.to_player_games(raw_match, raw_timeline, "") do
      {:ok, games} -> {:ok, games}
      {:error, _} -> {:skipped, :invalid_match}
    end
  end

  # Lane-Duell nur, wenn es beidseitig eindeutig ist (A hat B als Gegner und B hat A).
  # Matches.Core findet den Gegner je Spieler; bei doppelt besetzter Position in einem
  # Team hätte sonst nur eine Seite einen Gegner und das Duell zählte einseitig.
  defp mutual_opponents(games) do
    opponents = Map.new(games, &{&1.puuid, &1.opponent_puuid})

    Enum.map(games, fn %PlayerGame{} = game ->
      if game.opponent_puuid != nil and Map.get(opponents, game.opponent_puuid) == game.puuid,
        do: game,
        else: %PlayerGame{game | opponent_puuid: nil, opponent_champion_name: nil}
    end)
  end

  # --- Champion -------------------------------------------------------------

  defp champion_stat(%PlayerGame{} = game, patch, tier, shares) do
    {physical, magic, true_damage} = Map.get(shares, game.puuid, {0.0, 0.0, 0.0})

    %ChampionStat{
      patch: patch,
      tier: tier,
      champion: game.champion_name,
      role: game.team_position,
      games: 1,
      wins: win(game),
      kills: count(game.kills),
      deaths: count(game.deaths),
      assists: count(game.assists),
      physical_share: physical,
      magic_share: magic,
      true_share: true_damage
    }
  end

  # puuid → {physisch, magisch, echt} als Anteile; Teilnehmer ohne Schaden fehlen.
  defp damage_shares(%{"info" => %{"participants" => participants}}) do
    for %{"puuid" => puuid} = p <- participants, is_binary(puuid), into: %{} do
      sample = %{
        champion_name: puuid,
        physical: Map.get(p, "physicalDamageDealtToChampions"),
        magic: Map.get(p, "magicDamageDealtToChampions"),
        true_damage: Map.get(p, "trueDamageDealtToChampions")
      }

      case Map.values(EnemyTeamCore.damage_profiles([sample])) do
        [profile] -> {puuid, {profile.physical, profile.magic, profile.true_damage}}
        [] -> {puuid, {0.0, 0.0, 0.0}}
      end
    end
  end

  # --- Matchup --------------------------------------------------------------

  defp matchup(%PlayerGame{opponent_champion_name: opponent}, _patch, _tier)
       when opponent in [nil, ""],
       do: nil

  defp matchup(%PlayerGame{} = game, patch, tier) do
    {at_10, gold_10, cs_10, xp_10} =
      diffs(game.gold_diff_at_10, game.cs_diff_at_10, game.xp_diff_at_10)

    {at_15, gold_15, cs_15, xp_15} =
      diffs(game.gold_diff_at_15, game.cs_diff_at_15, game.xp_diff_at_15)

    %MatchupStat{
      patch: patch,
      tier: tier,
      champion: game.champion_name,
      role: game.team_position,
      opponent: game.opponent_champion_name,
      games: 1,
      wins: win(game),
      timeline_games_10: at_10,
      timeline_games_15: at_15,
      gold_diff_10: gold_10,
      gold_diff_15: gold_15,
      cs_diff_10: cs_10,
      cs_diff_15: cs_15,
      xp_diff_10: xp_10,
      xp_diff_15: xp_15
    }
  end

  defp diffs(gold, cs, xp) when is_integer(gold) and is_integer(cs) and is_integer(xp),
    do: {1, gold, cs, xp}

  defp diffs(_gold, _cs, _xp), do: {0, 0, 0, 0}

  # --- Builds ---------------------------------------------------------------

  defp builds(%PlayerGame{} = game, raw_match, raw_timeline, patch, tier, items) do
    case BuildsCore.derive(game, raw_match, raw_timeline) do
      {:ok, build} -> build_rows(game, build, patch, tier, items)
      {:error, _reason} -> []
    end
  end

  defp build_rows(game, %PlayerBuild{} = build, patch, tier, items) do
    finished = BuildsCore.finished_items(build, items)

    opponent =
      if game.opponent_champion_name in [nil, ""], do: nil, else: game.opponent_champion_name

    core = finished |> Enum.take(@core_size) |> join("-")
    keystone = if is_integer(build.keystone), do: Integer.to_string(build.keystone)

    general = [
      {:core, core},
      {:first_item, finished |> Enum.take(1) |> join("-")},
      {:keystone, keystone},
      {:spells, spells_key(build.summoner_spells)},
      {:skill_order, build.skill_order |> BuildsCore.skill_max_order() |> join(">")}
    ]

    against = if opponent, do: [{:core, core}, {:keystone, keystone}], else: []

    for {rows, opponent} <- [{general, ""}, {against, opponent}],
        {kind, key} <- rows,
        is_binary(key) do
      %BuildStat{
        patch: patch,
        tier: tier,
        champion: game.champion_name,
        role: game.team_position,
        kind: kind,
        key: key,
        opponent: opponent,
        games: 1,
        wins: win(game)
      }
    end
  end

  defp spells_key([a, b]), do: [a, b] |> Enum.sort() |> join("-")
  defp spells_key(_spells), do: nil

  defp join([], _separator), do: nil
  defp join(parts, separator), do: Enum.map_join(parts, separator, &to_string/1)

  # --- Hilfen ---------------------------------------------------------------

  defp win(%PlayerGame{win: true}), do: 1
  defp win(%PlayerGame{}), do: 0

  defp count(value) when is_integer(value) and value >= 0, do: value
  defp count(_value), do: 0
end
