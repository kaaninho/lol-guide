defmodule ElixirLolCode.Matchups.CoreMetaTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.LiveGame.Record
  alias ElixirLolCode.Matchups.{Card, Core}
  alias ElixirLolCode.Meta.{Blended, MatchupView, Source}

  defp view(win_rate, games, opts \\ []) do
    %MatchupView{
      champion: "Ahri",
      role: "MIDDLE",
      opponent: "Zed",
      source: %Source{
        patches: ["16.24"],
        tiers: ~w(SILVER GOLD),
        games: games,
        min_games: 30,
        low_sample?: games < 30
      },
      games: games,
      wins: round(games * win_rate / 100),
      win_rate: win_rate,
      gold: %{at_10: Keyword.get(opts, :gold_10, 120.0), at_15: 200.0},
      cs: %{at_10: 2.0, at_15: nil},
      timeline_games: %{at_10: games, at_15: games}
    }
  end

  defp card(wins, games, scope \\ :matchup) do
    %Card{
      champion: "Ahri",
      opponent: "Zed",
      record: %Record{games: games, wins: wins, losses: games - wins, win_rate: pct(wins, games)},
      scope: scope,
      lane: %{
        gold: %{at_10: -300.0, at_15: nil},
        cs: %{at_10: -4.0, at_15: nil},
        xp: %{at_10: nil, at_15: nil},
        games: 10
      }
    }
  end

  defp pct(_wins, 0), do: 0.0
  defp pct(wins, games), do: Float.round(wins * 100 / games, 1)

  test "without meta the card is unchanged" do
    card = card(3, 5)
    assert Core.put_meta(card, nil) == card
  end

  test "blends win rate and lane diffs with the meta" do
    card = Core.put_meta(card(6, 10), view(50.0, 800))

    assert %{view: %MatchupView{}} = card.meta
    # (6·100 + 20·50) / 30
    assert %Blended{value: 53.3, own: 60.0, own_games: 10, meta: 50.0, meta_games: 800} =
             card.meta.win_rate

    # (−300·10 + 20·120) / 30 = −20
    assert %Blended{value: -20.0, own: -300.0, meta: 120.0} = card.meta.gold.at_10
    assert %Blended{value: 200.0, own: nil, own_games: 0} = card.meta.gold.at_15
    assert %Blended{value: nil} = card.meta.cs.at_15
  end

  test "own lane values only count when the card is about the matchup itself" do
    card = Core.put_meta(card(0, 0, :champion), view(50.0, 800))
    assert %Blended{value: 120.0, own_games: 0} = card.meta.gold.at_10
  end

  test "tip when the meta wins a matchup the player loses, and vice versa" do
    assert Core.put_meta(card(2, 8), view(53.0, 800)).meta.tip =~
             "Die Meta gewinnt dieses Matchup (53,0 %)"

    assert Core.put_meta(card(6, 8), view(47.0, 800)).meta.tip =~
             "Du gewinnst dieses Matchup (75,0 %)"

    assert Core.put_meta(card(4, 8), view(52.0, 800)).meta.tip == nil
  end

  test "with few own games a solid meta judges the matchup" do
    assert Core.put_meta(card(1, 2), view(45.0, 800)).meta.tip =~ "schweres Matchup"
    assert Core.put_meta(card(0, 0), view(55.0, 800)).meta.tip =~ "gutes Matchup"
    assert Core.put_meta(card(0, 0), view(40.0, 12)).meta.tip == nil
  end
end
