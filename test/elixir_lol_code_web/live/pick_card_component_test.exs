defmodule ElixirLolCodeWeb.PickCardComponentTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias ElixirLolCode.PickHelper.MatchupCard
  alias ElixirLolCodeWeb.PickCardComponent

  defp render_card(build) do
    card = %MatchupCard{
      champion: "Ahri",
      opponent: "Fiddlesticks",
      role: "MIDDLE",
      kind: :pick,
      build: build
    }

    render_component(&PickCardComponent.card/1,
      id: "card",
      card: card,
      version: "16.24.1",
      names: %{"Ahri" => "Ahri"},
      notes_path: "/notes",
      games_path: "/games"
    )
  end

  test "core build icons carry the item name as title and alt" do
    html =
      render_card(%{
        items: [3020, 6655],
        item_names: ["Zauberschuhe", "Ludens Begleiter"],
        source: :meta,
        games: 120,
        win_rate: 53.0
      })

    assert html =~ ~s|alt="Zauberschuhe"|
    assert html =~ ~s|title="Zauberschuhe"|
    assert html =~ ~s|title="Ludens Begleiter"|
    assert html =~ ~s|data-item="6655"|
  end

  test "without names the tooltip falls back to the item id" do
    html = render_card(%{items: [3020], source: :meta, games: 120, win_rate: nil})
    assert html =~ ~s|title="Item 3020"|
  end
end
