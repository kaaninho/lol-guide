defmodule ElixirLolCode.Builds.CoreMetaTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Builds.{Core, PlayerBuild}
  alias ElixirLolCode.Insights.Row
  alias ElixirLolCode.Meta.{BuildRow, BuildsView, Source}

  defp source(games, low? \\ false) do
    %Source{
      patches: ["16.24"],
      tiers: ~w(SILVER GOLD),
      games: games,
      min_games: 30,
      low_sample?: low?
    }
  end

  defp row(kind, key, games, wins, share),
    do: %BuildRow{
      kind: kind,
      key: key,
      games: games,
      wins: wins,
      win_rate: Float.round(wins * 100 / games, 1),
      share: share,
      low_sample: games < 10
    }

  defp view(opponent_source \\ nil) do
    %BuildsView{
      champion: "Ahri",
      role: "MIDDLE",
      source: source(500),
      opponent: "Zed",
      opponent_source: opponent_source,
      rows: %{
        core: [row(:core, [6655, 4645, 3089], 200, 110, 40.0)],
        first_item: [row(:first_item, 6655, 300, 160, 60.0)],
        keystone: [row(:keystone, 8112, 400, 210, 80.0), row(:keystone, 8229, 100, 50, 20.0)],
        spells: [row(:spells, [4, 14], 450, 230, 90.0)],
        skill_order: [row(:skill_order, ["Q", "W", "E"], 480, 250, 96.0)]
      },
      vs_opponent: %{keystone: [row(:keystone, 8229, 40, 25, 66.7)], core: []}
    }
  end

  @catalogs [
    items: %{
      6655 => %{name: "Ludens"},
      4645 => %{name: "Schattenflamme"},
      3089 => %{name: "Rabadon"}
    },
    runes: %{8112 => %{name: "Elektrokution"}},
    spells: %{4 => %{name: "Blitz"}, 14 => %{name: "Entzünden"}}
  ]

  test "nil without meta" do
    assert Core.meta_sections(nil, []) == nil
  end

  test "sections with labels, share and lookup by key" do
    sections = Core.meta_sections(view(), @catalogs)

    assert sections.role == "MIDDLE"

    assert %{rows: [%Row{label: "Ludens → Schattenflamme → Rabadon", metrics: %{share: 40.0}}]} =
             sections.item_cores

    assert %Row{win_rate: 52.5, games: 400, losses: 190} = sections.keystones.by_key[8112]
    assert sections.keystones.by_key[8229].label == "Rune 8229"
    assert sections.summoner_spells.by_key[[4, 14]].label == "Blitz + Entzünden"
    assert sections.skill_orders.by_key[["Q", "W", "E"]].label == "Q > W > E"
    refute sections.keystones.vs_opponent?
    assert sections.keystones.source.games == 500
  end

  test "core and keystone against the opponent when there are enough games" do
    sections = Core.meta_sections(view(source(40)), @catalogs)

    assert %{vs_opponent?: true, rows: [%Row{key: 8229, games: 40}]} = sections.keystones
    assert sections.keystones.source.games == 40
    assert %{vs_opponent?: true, rows: []} = sections.item_cores
    refute sections.first_items.vs_opponent?

    few = Core.meta_sections(view(source(12, true)), @catalogs)
    refute few.keystones.vs_opponent?
  end

  test "main_role/2 is the most common own position with the champion" do
    builds = [
      %PlayerBuild{match_id: "1", puuid: "P", champion_name: "Ahri", team_position: "MIDDLE"},
      %PlayerBuild{match_id: "2", puuid: "P", champion_name: "Ahri", team_position: "MIDDLE"},
      %PlayerBuild{match_id: "3", puuid: "P", champion_name: "Ahri", team_position: "TOP"},
      %PlayerBuild{match_id: "4", puuid: "P", champion_name: "Zed", team_position: "TOP"},
      %PlayerBuild{match_id: "5", puuid: "P", champion_name: "Zed", team_position: "TOP"}
    ]

    assert Core.main_role(builds, "Ahri") == "MIDDLE"
    assert Core.main_role(builds, "Lux") == nil
  end
end
