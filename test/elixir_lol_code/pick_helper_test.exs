defmodule ElixirLolCode.PickHelperTest do
  use ExUnit.Case, async: false

  import ElixirLolCode.InsightsFactory
  import ElixirLolCode.MetaFixtures

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    DeathStoreMemory,
    MatchStoreMemory,
    MetaStoreMemory,
    NotesStoreMemory
  }

  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.Deaths.GameDeaths
  alias ElixirLolCode.{Meta, PickHelper}
  alias ElixirLolCode.Notes.Note
  alias ElixirLolCode.PickHelper.{MatchupCard, Result}

  setup do
    MatchStoreMemory.reset()
    MetaStoreMemory.reset()
    BuildStoreMemory.reset()
    DeathStoreMemory.reset()
    NotesStoreMemory.reset()
    Meta.clear_cache()
    on_exit(&Meta.clear_cache/0)
    :ok
  end

  test "role defaults to the opponent's meta role; both lists come from own games and meta" do
    MatchStoreMemory.put_games(
      for i <- 1..4 do
        game(
          puuid: "me",
          champion_name: "Garen",
          team_position: "TOP",
          win: i <= 3,
          opponent_champion_name: "Yasuo"
        )
      end ++ [game(puuid: "me", champion_name: "Ahri", team_position: "MIDDLE")]
    )

    fill_summary(10)

    ingest_rows([
      champion_stat("Yasuo", "TOP", 300, 150),
      champion_stat("Yasuo", "MIDDLE", 100, 50),
      matchup_stat("Garen", "TOP", "Yasuo", 380, 198),
      matchup_stat("Malphite", "TOP", "Yasuo", 412, 231)
    ])

    assert %Result{role: "TOP", role_source: :meta, meta?: true} =
             result = PickHelper.suggest("me", "Yasuo")

    assert [%{champion: "Garen", own_games: 4, meta_games: 380}] = result.picks
    assert [%{champion: "Malphite", own_games: 0}] = result.counters

    assert %Result{role: "MIDDLE", role_source: :chosen, meta?: false, counters: []} =
             PickHelper.suggest("me", "Yasuo", role: "MIDDLE")
  end

  test "suggestions carry reasons with display names" do
    MatchStoreMemory.put_games(
      for i <- 1..3 do
        game(
          puuid: "me",
          champion_name: "Garen",
          team_position: "TOP",
          win: i <= 2,
          opponent_champion_name: "MonkeyKing"
        )
      end
    )

    assert %Result{picks: [pick]} = PickHelper.suggest("me", "MonkeyKing", role: "TOP")

    assert pick.reasons == [
             "Deine Bilanz gegen Wukong: 2/1 (67 %) – nur eigene Spiele, keine Meta-Daten zum Duell."
           ]
  end

  test "matchup_card/5 reads own games, notes, builds, deaths and the meta from local stores" do
    games =
      for i <- 1..3 do
        game(
          puuid: "me",
          match_id: "EUW1_C#{i}",
          champion_name: "Ahri",
          team_position: "MIDDLE",
          win: i <= 2,
          opponent_champion_name: "Zed",
          gold_diff_at_15: 250
        )
      end

    MatchStoreMemory.put_games(games)

    {:ok, _} =
      NotesStoreMemory.put_note(%Note{
        puuid: "me",
        champion: "Ahri",
        opponent: "Zed",
        text: "Früh Ward setzen"
      })

    :ok =
      BuildStoreMemory.store_builds(
        for g <- games do
          %PlayerBuild{
            match_id: g.match_id,
            puuid: "me",
            champion_name: "Ahri",
            opponent_champion_name: "Zed",
            team_position: "MIDDLE",
            win: g.win,
            item_purchases: [6655, 4645, 3089]
          }
        end
      )

    :ok =
      DeathStoreMemory.store_game_deaths(
        "me",
        [%GameDeaths{match_id: "EUW1_C1", puuid: "me", deaths: []}],
        []
      )

    fill_summary(10)
    ingest_rows([matchup_stat("Ahri", "MIDDLE", "Zed", 380, 198)])

    assert %{card: %MatchupCard{} = card, version: version} =
             PickHelper.matchup_card("me", "Ahri", "Zed", "MIDDLE")

    assert is_binary(version)
    assert Enum.any?(card.reasons, &(&1 =~ "Deine Bilanz gegen Zed: 2/1 (67 %) – plus Meta 52 %"))
    assert [%Note{text: "Früh Ward setzen"}] = card.notes
    assert %{items: [6655, 4645, 3089], source: :own_matchup, games: 3} = card.build
    assert card.lane.own.gold_15 == 250
    assert length(card.recent) == 3
    assert card.deaths == %{pattern: nil, deaths: 0, games: 1}

    assert %{card: %MatchupCard{kind: :counter, reasons: [counter]}} =
             PickHelper.matchup_card("me", "Ahri", "Zed", "MIDDLE", kind: :counter)

    assert counter =~ "Meta-Konter: 52 % aus 380 Spielen gegen Zed"
  end
end
