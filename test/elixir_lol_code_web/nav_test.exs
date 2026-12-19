defmodule ElixirLolCodeWeb.NavTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCodeWeb.Nav

  @default %{platform: "euw1", slug: "Kaaninho-EUW"}

  test "pages without a player use the default player" do
    assert Nav.build("/", @default) == %{active: :overview, player: @default, viewing?: false}
    assert %{active: :search, player: @default} = Nav.build("/search", @default)
    assert %{active: :meta, player: @default} = Nav.build("/meta/Ahri", @default)
    assert %{active: :settings, player: @default} = Nav.build("/settings", @default)
    assert %{active: nil, player: nil} = Nav.build("/unbekannt", nil)
    assert %{active: nil, player: @default} = Nav.build(nil, @default)
  end

  test "summoner pages use the viewed player and their section" do
    viewed = %{platform: "na1", slug: "Faker Fan-EUW"}

    for {suffix, section} <- [
          {"", :games},
          {"/live", :live},
          {"/insights", :insights},
          {"/goals", :goals},
          {"/lane", :lane},
          {"/builds", :builds},
          {"/notes", :notes},
          {"/games/EUW1_123", :games}
        ] do
      assert Nav.build("/summoners/na1/Faker%20Fan-EUW" <> suffix, @default) ==
               %{active: section, player: viewed, viewing?: true}
    end
  end

  test "player/1 builds the link target of a tracked player" do
    assert Nav.player(nil) == nil

    assert Nav.player(%TrackedPlayer{
             puuid: "P",
             platform: "euw1",
             game_name: "Kaaninho",
             tag_line: "EUW"
           }) == @default
  end
end
