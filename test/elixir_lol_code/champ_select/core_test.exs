defmodule ElixirLolCode.ChampSelect.CoreTest do
  use ExUnit.Case, async: true

  import ElixirLolCode.InsightsFactory

  alias ElixirLolCode.ChampSelect.{Core, Session, Suggestion}
  alias ElixirLolCode.Meta.{ChampionView, MatchupView, Source}

  @fixture Path.expand("../../support/fixtures/champ_select/session.json", __DIR__)
  @ids %{
    "103" => "Ahri",
    "136" => "AurelionSol",
    "31" => "Chogath",
    "62" => "MonkeyKing",
    "99" => "Lux",
    "86" => "Garen",
    "64" => "LeeSin",
    "222" => "Jinx",
    "412" => "Thresh",
    "238" => "Zed"
  }

  defp raw, do: @fixture |> File.read!() |> Jason.decode!()

  defp source(games),
    do: %Source{patches: ["16.24"], tiers: ["SILVER", "GOLD"], games: games, min_games: 30}

  defp matchup(champion, opponent, win_rate, games \\ 500) do
    %MatchupView{
      champion: champion,
      role: "MIDDLE",
      opponent: opponent,
      source: source(games),
      win_rate: win_rate,
      games: games
    }
  end

  # Meta-Duell mit passenden Siegen (für Konter, die mit Siegen/Spielen ranken).
  defp duel(champion, opponent, win_rate, games),
    do: %{matchup(champion, opponent, win_rate, games) | wins: round(win_rate * games / 100)}

  defp champion_view(champion, win_rate, games \\ 1000) do
    %ChampionView{
      champion: champion,
      role: "MIDDLE",
      source: source(games),
      win_rate: win_rate,
      games: games
    }
  end

  defp games(champion, n, wins, attrs \\ []) do
    for i <- 1..n do
      game(Keyword.merge([champion_name: champion, win: i <= wins], attrs))
    end
  end

  describe "session/2" do
    test "parses a realistic session from the local player's view" do
      assert {:ok, %Session{} = session} = Core.session(raw(), @ids)

      assert session.phase == :ban_pick
      assert session.role == "MIDDLE"
      assert session.my_champion == "Ahri"
      refute session.locked?
      assert session.my_action == :pick
      assert Enum.sort(session.bans) == ["AurelionSol", "Garen", "Thresh"]
      assert session.enemies == [%{champion: "Zed", role: nil}, %{champion: "Jinx", role: nil}]

      assert %{champion: nil, intent: "Chogath", role: "TOP"} in session.allies
      assert %{champion: "LeeSin", intent: nil, role: "JUNGLE"} in session.allies
      assert length(session.allies) == 4
    end

    test "own completed ban: none in the fixture (empty ban), else its champion" do
      assert {:ok, %Session{my_ban: nil}} = Core.session(raw(), @ids)

      raw =
        Map.update!(raw(), "actions", fn [bans | rest] ->
          [
            Enum.map(bans, &if(&1["actorCellId"] == 2, do: %{&1 | "championId" => 62}, else: &1))
            | rest
          ]
        end)

      assert {:ok, %Session{my_ban: "MonkeyKing"}} = Core.session(raw, @ids)
    end

    test "teams: enemy positions, picks only from completed actions, ally hovers" do
      raw =
        raw()
        |> Map.update!("theirTeam", fn [zed | rest] ->
          [Map.put(zed, "assignedPosition", "MIDDLE") | rest]
        end)
        |> Map.update!("actions", fn actions ->
          actions ++
            [
              [
                # Gegner-Hover (nicht abgeschlossen) bleibt unsichtbar, abgeschlossener Pick
                # ohne theirTeam-Eintrag zählt.
                %{
                  "actorCellId" => 7,
                  "championId" => 99,
                  "completed" => false,
                  "isAllyAction" => false,
                  "isInProgress" => true,
                  "type" => "pick"
                },
                %{
                  "actorCellId" => 8,
                  "championId" => 31,
                  "completed" => true,
                  "isAllyAction" => false,
                  "isInProgress" => false,
                  "type" => "pick"
                }
              ]
            ]
        end)

      {:ok, session} = Core.session(raw, @ids)

      assert session.enemies == [
               %{champion: "Zed", role: "MIDDLE"},
               %{champion: "Jinx", role: nil},
               %{champion: "Chogath", role: nil}
             ]

      refute Enum.any?(session.enemies, &(&1.champion == "Lux"))
      assert %{champion: nil, intent: "Chogath", role: "TOP"} in session.allies
    end

    test "bans: completed ban actions and both teams' ban lists, without hovers or duplicates" do
      raw =
        raw()
        |> Map.put("bans", %{"myTeamBans" => [86], "theirTeamBans" => []})
        |> Map.update!("actions", fn [bans | rest] ->
          [
            bans ++
              [
                %{
                  "actorCellId" => 9,
                  "championId" => 62,
                  "completed" => true,
                  "isAllyAction" => false,
                  "type" => "ban"
                },
                %{
                  "actorCellId" => 3,
                  "championId" => 99,
                  "completed" => false,
                  "isAllyAction" => true,
                  "isInProgress" => true,
                  "type" => "ban"
                }
              ]
            | rest
          ]
        end)

      {:ok, session} = Core.session(raw, @ids)
      assert Enum.sort(session.bans) == ["AurelionSol", "Garen", "MonkeyKing", "Thresh"]
    end

    test "no player names end up in the session" do
      {:ok, session} = Core.session(raw(), @ids)
      refute inspect(session) =~ "Faker"
    end

    test "unknown champion ids are dropped, locked pick and finalization are read" do
      raw =
        raw()
        |> put_in(["timer", "phase"], "FINALIZATION")
        |> Map.update!("actions", fn actions ->
          List.update_at(actions, 4, fn [mine | rest] ->
            [%{mine | "completed" => true, "isInProgress" => false} | rest]
          end)
        end)
        |> Map.put("bans", %{"myTeamBans" => [999_999], "theirTeamBans" => []})

      assert {:ok, session} = Core.session(raw, @ids)
      assert session.phase == :finalization
      assert session.locked?
      assert session.my_action == nil
      refute 999_999 in session.bans
    end

    test "missing role (blind pick) and empty actions" do
      raw =
        raw()
        |> Map.put("actions", [])
        |> Map.put("bans", %{})
        |> Map.update!("myTeam", fn team ->
          Enum.map(team, &Map.put(&1, "assignedPosition", ""))
        end)

      assert {:ok, %Session{role: nil, bans: [], my_action: nil}} = Core.session(raw, @ids)
    end

    test "invalid input" do
      assert Core.session(%{}, @ids) == {:error, :invalid_session}
      assert Core.session(nil, @ids) == {:error, :invalid_session}

      assert Core.session(%{"localPlayerCellId" => 7, "myTeam" => []}, @ids) ==
               {:error, :invalid_session}
    end
  end

  describe "taken/1" do
    test "bans, enemy picks and ally picks; own champion only once locked, no hovers" do
      session = %Session{
        bans: ["Garen"],
        enemies: [%{champion: "Zed", role: nil}],
        allies: [
          %{champion: "LeeSin", intent: nil, role: "JUNGLE"},
          %{champion: nil, intent: "Chogath", role: "TOP"}
        ],
        my_champion: "Ahri"
      }

      assert Core.taken(session) == ~w(Garen Zed LeeSin)
      assert Core.taken(%{session | locked?: true}) == ~w(Garen Zed LeeSin Ahri)
    end
  end

  describe "role/2 and main_role/1" do
    test "assigned position wins, otherwise the most played role" do
      games = games("Ahri", 3, 1, team_position: "TOP") ++ games("Zed", 1, 1)
      assert Core.role(%Session{role: "UTILITY"}, games) == {"UTILITY", :assigned}
      assert Core.role(%Session{}, games) == {"TOP", :main_role}
      assert Core.role(%Session{}, []) == {nil, nil}
    end

    test "remakes and empty positions do not count" do
      games =
        games("Ahri", 3, 1, team_position: "TOP", remake: true) ++
          games("Ahri", 1, 1, team_position: "") ++ games("Ahri", 1, 1)

      assert Core.main_role(games) == "MIDDLE"
    end
  end

  describe "lane_opponent/3" do
    test "same position from the session, else the only enemy whose meta role matches" do
      session = %Session{enemies: [%{champion: "Zed", role: nil}, %{champion: "Jinx", role: nil}]}
      roles = %{"Zed" => "MIDDLE", "Jinx" => "BOTTOM"}

      assert Core.lane_opponent(session, "MIDDLE", roles) == {"Zed", :meta_role}
      assert Core.lane_opponent(session, "TOP", roles) == {nil, nil}
      assert Core.lane_opponent(session, nil, roles) == {nil, nil}

      positioned = %{session | enemies: [%{champion: "Lux", role: "MIDDLE"} | session.enemies]}
      assert Core.lane_opponent(positioned, "MIDDLE", roles) == {"Lux", :position}
    end

    test "two candidates are ambiguous" do
      session = %Session{enemies: [%{champion: "Zed", role: nil}, %{champion: "Lux", role: nil}]}

      assert Core.lane_opponent(session, "MIDDLE", %{"Zed" => "MIDDLE", "Lux" => "MIDDLE"}) ==
               {nil, nil}
    end
  end

  describe "picks/1" do
    test "without a lane opponent: own pool in the role blended with the champion meta" do
      games =
        games("Ahri", 10, 6) ++
          games("Lux", 4, 4) ++ games("Garen", 5, 5, team_position: "TOP")

      picks =
        Core.picks(%{
          session: %Session{},
          games: games,
          role: "MIDDLE",
          meta_champions: %{"Ahri" => champion_view("Ahri", 52.0)},
          names: %{"Ahri" => "Ahri"}
        })

      assert [%Suggestion{champion: "Lux"}, %Suggestion{champion: "Ahri"} = ahri] = picks
      assert ahri.basis == :champion
      # (6 · 100 + 20 · 52) / (10 + 20) = 54,7
      assert ahri.win_rate.value == 54.7
      assert ahri.win_rate.own_games == 10
      assert ahri.meta_source.games == 1000
      assert ahri.pool_games == 10
      assert ahri.reason == "Ahri: 10 Spiele in der Rolle, du 60,0 % · Meta 52,0 %"

      # Lux ohne Meta: angezeigt 100 %, gerankt mit 50 % als Ersatz: (400 + 1000) / 24 = 58,3
      [lux | _] = picks
      assert lux.win_rate.value == 100.0
      assert lux.score == 58.3
      assert lux.meta_source == nil
      assert lux.reason =~ "keine Meta-Daten"
    end

    test "with a lane opponent: own record against him blended with the meta matchup" do
      games =
        games("Ahri", 6, 4, opponent_champion_name: "Zed") ++
          games("Ahri", 4, 2) ++ games("Lux", 8, 4)

      picks =
        Core.picks(%{
          session: %Session{},
          games: games,
          role: "MIDDLE",
          opponent: "Zed",
          meta_matchups: %{
            {"Ahri", "Zed"} => matchup("Ahri", "Zed", 47.0),
            {"Lux", "Zed"} => matchup("Lux", "Zed", 55.0)
          },
          names: %{"Zed" => "Zed"}
        })

      assert [%Suggestion{champion: "Lux"} = lux, %Suggestion{champion: "Ahri"} = ahri] = picks
      assert lux.basis == :matchup and lux.opponent == "Zed"
      assert lux.win_rate.value == 55.0

      # Rollen-Schnitt 10/18 = 55,6 %; Lux 4/8 → Comfort (400 + 20 · 55,6) / 28 − 55,6 = −1,6 · 0,5
      # Comfort −0,8 bleibt unter der Satz-Schwelle → nur der Matchup-Satz.
      assert lux.reason ==
               "Nur Meta-Daten: Lux gewinnt 55 % gegen Zed aus 500 Spielen – du hast das Duell noch nie gespielt."

      assert lux.score == 54.2
      # (4 · 100 + 20 · 47) / 26 = 51,5; Comfort Ahri 6/10 → +0,7
      assert ahri.win_rate.value == 51.5
      assert ahri.score == 52.2
      assert ahri.reason =~ "Deine Bilanz gegen Zed: 4/2 (67 %) – plus Meta 47 %"
    end

    test "with a lane opponent the score is the pick helper's combined score" do
      games =
        games("Ahri", 20, 15) ++
          games("Lux", 20, 8) ++ games("Lux", 1, 1, opponent_champion_name: "Zed")

      meta = %{
        {"Ahri", "Zed"} => matchup("Ahri", "Zed", 50.0),
        {"Lux", "Zed"} => matchup("Lux", "Zed", 50.0)
      }

      picks =
        Core.picks(%{
          session: %Session{},
          games: games,
          role: "MIDDLE",
          opponent: "Zed",
          meta_matchups: meta
        })

      # gleiche Meta, aber Ahri ist dein Comfort-Pick → vorne, obwohl Lux 1/1 gegen Zed hat
      assert [%Suggestion{champion: "Ahri"} = ahri, %Suggestion{champion: "Lux"} = lux] = picks

      expected =
        ElixirLolCode.PickHelper.Core.pick(%{
          champion: "Lux",
          opponent: "Zed",
          versus: {1, 1},
          champion_record: {9, 21},
          baseline: ElixirLolCode.PickHelper.Core.baseline(games, "MIDDLE"),
          meta: meta[{"Lux", "Zed"}]
        })

      assert lux.score == expected.score
      assert lux.win_rate == expected.matchup
      assert ahri.score > lux.score
    end

    test "the draft adds a small capped bonus with reasons, the matchup still dominates" do
      games = games("Lux", 8, 4) ++ games("Talon", 8, 4)

      champions = %{
        "Lux" => %{name: "Lux", tags: ["Mage", "Support"], attack: 2, magic: 9},
        "Talon" => %{name: "Talon", tags: ["Assassin"], attack: 9, magic: 1},
        "Zed" => %{name: "Zed", tags: ["Assassin"], attack: 9, magic: 1},
        "Jinx" => %{name: "Jinx", tags: ["Marksman"], attack: 9, magic: 4}
      }

      # Verbündete: Zed gepickt, Jinx gehovert → nur AD.
      session = %Session{
        allies: [
          %{champion: "Zed", intent: nil, role: "JUNGLE"},
          %{champion: nil, intent: "Jinx", role: "BOTTOM"}
        ]
      }

      draft = ElixirLolCode.ChampSelect.Draft.context(session, %{champions: champions})

      picks = fn talon_meta, draft ->
        Core.picks(%{
          session: session,
          games: games,
          role: "MIDDLE",
          opponent: "Yasuo",
          meta_matchups: %{
            {"Lux", "Yasuo"} => matchup("Lux", "Yasuo", 50.0),
            {"Talon", "Yasuo"} => matchup("Talon", "Yasuo", talon_meta)
          },
          draft: draft
        })
      end

      # Ohne Draft-Lage: Talon (52 %) vor Lux (50 %).
      assert [%{champion: "Talon"}, %{champion: "Lux"} = plain] = picks.(52.0, nil)
      assert plain.draft.points == 0

      # Mit: Lux bringt Magieschaden → +3 und vorne.
      assert [%{champion: "Lux"} = lux, %{champion: "Talon"} = talon] = picks.(52.0, draft)
      assert lux.score == plain.score + 3
      assert lux.draft.points == 3

      assert [%{text: "Dein Team hat bisher nur AD-Schaden – Lux bringt Magieschaden (+3)"}] =
               lux.draft.reasons

      assert talon.draft.reasons == []

      # Ein klar besseres Matchup (58 %) schlägt der gedeckelte Zuschlag nicht.
      assert [%{champion: "Talon"}, %{champion: "Lux"}] = picks.(58.0, draft)
    end

    test "falls back to the champion basis when there is nothing on the matchup" do
      [pick] =
        Core.picks(%{
          session: %Session{},
          games: games("Ahri", 3, 2),
          role: "MIDDLE",
          opponent: "Zed"
        })

      assert pick.basis == :champion
      assert pick.opponent == nil
    end

    test "banned and picked champions and teammates' hovers are excluded, the own hover is not" do
      games = Enum.flat_map(~w(Ahri Zed Lux Garen Chogath), &games(&1, 3, 2))

      session = %Session{
        my_champion: "Ahri",
        bans: ["Garen"],
        enemies: [%{champion: "Zed", role: nil}],
        allies: [%{champion: nil, intent: "Chogath", role: "TOP"}]
      }

      picks = Core.picks(%{session: session, games: games, role: "MIDDLE"})
      assert picks |> Enum.map(& &1.champion) |> Enum.sort() == ["Ahri", "Lux"]
    end

    test "no role or no games → no picks" do
      assert Core.picks(%{session: %Session{}, games: games("Ahri", 3, 2), role: nil}) == []
      assert Core.picks(%{session: %Session{}, games: [], role: "MIDDLE"}) == []
    end
  end

  describe "counters/1" do
    defp counter_input(extra) do
      Map.merge(
        %{
          session: %Session{
            bans: ["Garen"],
            enemies: [%{champion: "Zed", role: nil}]
          },
          # Pool: Ahri (5 Spiele), Lux (2 Spiele) – beide gelten als „dein Pool“.
          games: games("Ahri", 5, 3) ++ games("Lux", 2, 1),
          role: "MIDDLE",
          opponent: "Zed",
          meta_against: [
            duel("Malzahar", "Zed", 56.0, 400),
            duel("Lissandra", "Zed", 54.0, 300),
            duel("Garen", "Zed", 60.0, 300),
            duel("Lux", "Zed", 58.0, 300),
            duel("Vex", "Zed", 53.0, 200),
            duel("Galio", "Zed", 52.5, 200),
            duel("Kassadin", "Zed", 51.0, 900)
          ],
          names: %{"Zed" => "Zed"}
        },
        extra
      )
    end

    test "meta counters against the lane opponent, without pool, banned and picked champions" do
      counters = Core.counters(counter_input(%{}))

      # Garen gebannt, Lux im Pool, Kassadin unter 52 % → Top 3 der übrigen.
      assert Enum.map(counters, & &1.champion) == ["Malzahar", "Lissandra", "Vex"]

      [malzahar | _] = counters
      assert malzahar.opponent == "Zed"
      assert malzahar.role == "MIDDLE"
      assert [reason] = malzahar.reasons
      assert reason =~ "Meta-Konter: 56 % aus 400 Spielen gegen Zed"
    end

    test "the draft bonus re-ranks counters and adds its reason" do
      champions = %{
        "Malzahar" => %{name: "Malzahar", tags: ["Mage", "Assassin"], attack: 2, magic: 9},
        "Galio" => %{name: "Galio", tags: ["Tank", "Mage"], attack: 1, magic: 6},
        "Talon" => %{name: "Talon", tags: ["Assassin"], attack: 9, magic: 1},
        "Ahri" => %{name: "Ahri", tags: ["Mage", "Assassin"], attack: 3, magic: 8},
        "Jinx" => %{name: "Jinx", tags: ["Marksman"], attack: 9, magic: 4}
      }

      # Drei Verbündete mit gemischtem Schaden, ohne Tank und ohne harte Kontrolle.
      session = %Session{
        enemies: [%{champion: "Zed", role: nil}],
        allies: [
          %{champion: "Talon", intent: nil, role: "JUNGLE"},
          %{champion: "Jinx", intent: nil, role: "BOTTOM"},
          %{champion: nil, intent: "Ahri", role: "UTILITY"}
        ]
      }

      draft = ElixirLolCode.ChampSelect.Draft.context(session, %{champions: champions})

      input =
        counter_input(%{
          session: session,
          meta_against: [duel("Malzahar", "Zed", 56.0, 400), duel("Galio", "Zed", 53.0, 300)]
        })

      assert [%{champion: "Malzahar"}, %{champion: "Galio"}] = Core.counters(input)

      # Galio: Frontline +2, Engage/CC +2 → vor Malzahar.
      assert [%{champion: "Galio"} = galio, %{champion: "Malzahar"} = malzahar] =
               Core.counters(Map.put(input, :draft, draft))

      assert [_meta, frontline, cc] = galio.reasons

      assert frontline ==
               "Team: Deinem Team fehlt noch eine Frontline – Galio kann vorne stehen (+2)."

      assert cc =~ "Galio bringt Engage/CC (+2)"
      assert length(malzahar.reasons) == 1
    end

    test "no lane opponent or no role → no counters" do
      assert Core.counters(counter_input(%{opponent: nil})) == []
      assert Core.counters(counter_input(%{role: nil})) == []
    end
  end

  describe "bans/1" do
    test "threat × frequency from own lane games, blended with the meta for the own champion" do
      games =
        games("Ahri", 5, 1, opponent_champion_name: "Zed") ++
          games("Ahri", 4, 1, opponent_champion_name: "Lux") ++
          games("Ahri", 6, 5, opponent_champion_name: "Garen") ++
          games("Ahri", 1, 0, opponent_champion_name: "Jinx")

      bans =
        Core.bans(%{
          session: %Session{my_champion: "Ahri"},
          games: games,
          role: "MIDDLE",
          meta_matchups: %{
            {"Ahri", "Zed"} => matchup("Ahri", "Zed", 46.0),
            {"Ahri", "Lux"} => matchup("Ahri", "Lux", 51.0)
          },
          names: %{"Ahri" => "Ahri", "Zed" => "Zed"}
        })

      # Zed: (100 + 920) / 25 = 40,8 → Bedrohung 9,2 × 5/16 Spiele = 2,9;
      # Lux: (100 + 1020) / 24 = 46,7 → 3,3 × 25 % = 0,8; Jinx: (0 + 1000) / 21 = 47,6 →
      # 2,4 × 6,25 % = 0,15; Garen über 50 % → raus. Ohne Meta-Pickraten: eigener Anteil.
      assert Enum.map(bans, & &1.champion) == ["Zed", "Lux", "Jinx"]
      [zed, lux, _jinx] = bans
      assert zed.win_rate.value == 40.8
      assert zed.frequency == 31.3
      assert zed.own_share == 31.3
      assert zed.meta_pick_rate == nil
      assert_in_delta zed.score, 9.2 * 31.25 / 100, 0.01
      assert zed.score > lux.score
      assert zed.meta_source.games == 500

      assert zed.reason ==
               "Banne Zed: du 1 von 5 gegen ihn gewonnen, in 31 % deiner Mid-Spiele dabei · " <>
                 "Meta 46,0 % für Ahri"
    end

    test "meta pick rates shrink the frequency and add frequent meta champions" do
      games = games("Ahri", 10, 5) ++ games("Ahri", 2, 0, opponent_champion_name: "Zed")

      bans =
        Core.bans(%{
          session: %Session{my_champion: "Ahri"},
          games: games,
          role: "MIDDLE",
          pick_rates: %{"Veigar" => 8.0, "Zed" => 6.0, "Syndra" => 4.0},
          meta_matchups: %{
            {"Ahri", "Veigar"} => matchup("Ahri", "Veigar", 44.0, 300),
            {"Ahri", "Zed"} => matchup("Ahri", "Zed", 48.0, 300)
          }
        })

      # Zed: Winrate (0 + 960) / 22 = 43,6; Häufigkeit (200 + 20 · 3) / 32 = 8,1 %.
      # Veigar: nie gespielt, Winrate = Meta 44; Häufigkeit (0 + 20 · 4) / 32 = 2,5 %.
      # Syndra: keine Meta-Daten zum Duell → keine Bedrohung → kein Vorschlag.
      assert [%Suggestion{champion: "Zed"} = zed, %Suggestion{champion: "Veigar"} = veigar] = bans

      assert zed.frequency == 8.1
      assert zed.own_share == 16.7
      assert zed.meta_pick_rate == 6.0

      assert zed.reason ==
               "Banne Zed: du 0 von 2 gegen ihn gewonnen, in 17 % deiner Mid-Spiele dabei, " <>
                 "Meta-Pickrate 6 % · Meta 48,0 % für Ahri"

      assert veigar.frequency == 2.5
      assert veigar.win_rate.own_games == 0
      assert_in_delta veigar.score, 6.0 * 2.5 / 100, 0.01

      assert veigar.reason ==
               "Banne Veigar: noch kein eigenes Duell, Meta-Pickrate 8 % · Meta 44,0 % für Ahri"
    end

    test "without an own champion the pool is the meta reference (weighted by games)" do
      games =
        games("Ahri", 6, 3) ++
          games("Lux", 4, 2) ++ games("Ahri", 2, 0, opponent_champion_name: "Zed")

      [zed] =
        Core.bans(%{
          session: %Session{},
          games: games,
          role: "MIDDLE",
          meta_matchups: %{
            {"Ahri", "Zed"} => matchup("Ahri", "Zed", 40.0, 300),
            {"Lux", "Zed"} => matchup("Lux", "Zed", 60.0, 100)
          }
        })

      # Meta (40 · 300 + 60 · 100) / 400 = 45 aus 400 Spielen
      assert zed.win_rate.meta == 45.0
      assert zed.win_rate.meta_games == 400
      assert zed.reason =~ "für deinen Pool"
    end

    test "banned, picked, hovered and the own champion are excluded; top 3 only" do
      games =
        Enum.flat_map(
          ~w(Zed Lux Garen Chogath Ahri Syndra Veigar Talon),
          &games("Ahri", 3, 0, opponent_champion_name: &1)
        )

      session = %Session{
        my_champion: "Ahri",
        bans: ["Garen"],
        enemies: [%{champion: "Zed", role: nil}],
        allies: [%{champion: nil, intent: "Chogath", role: "TOP"}]
      }

      bans = Core.bans(%{session: session, games: games, role: "MIDDLE"})
      assert Enum.map(bans, & &1.champion) == ["Lux", "Syndra", "Talon"]
    end

    test "no role → no bans" do
      games = games("Ahri", 3, 0, opponent_champion_name: "Zed")
      assert Core.bans(%{session: %Session{}, games: games, role: nil}) == []
    end
  end

  test "ban_candidates/3: own lane opponents first, then the meta top by pick rate" do
    games = games("Ahri", 2, 0, opponent_champion_name: "Zed")
    rates = Map.new(1..12, &{"Champ#{&1}", &1 * 1.0}) |> Map.put("zed", 20.0)

    candidates = Core.ban_candidates(games, "MIDDLE", rates)

    assert [%{champion: "Zed", games: 2, wins: 0} | meta] = candidates
    # Top 10 nach Pickrate: zed (schon dabei) + Champ12 … Champ4.
    assert Enum.map(meta, & &1.champion) == Enum.map(12..4//-1, &"Champ#{&1}")
    assert Enum.all?(meta, &(&1.games == 0))
    assert Core.ban_candidates(games, nil, rates) == []
  end

  test "key/1 ignores phase and timer but not picks and bans" do
    {:ok, session} = Core.session(raw(), @ids)
    assert Core.key(session) == Core.key(%{session | phase: :finalization, my_action: nil})
    refute Core.key(session) == Core.key(%{session | bans: ["Lux" | session.bans]})
  end
end
