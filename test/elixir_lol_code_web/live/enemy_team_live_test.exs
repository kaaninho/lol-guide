defmodule ElixirLolCodeWeb.EnemyTeamLiveTest do
  # Globale Fakes (LiveClient, Memory-Stores, StaticData-/Profil-Cache) → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import ElixirLolCode.EnemyTeamFixtures
  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    LiveClientFake,
    MatchStoreMemory,
    MetaStoreMemory
  }

  alias ElixirLolCode.{EnemyTeam, Meta, MetaFixtures, StaticData}
  alias ElixirLolCodeWeb.EnemyTeamComponents

  @path "/summoners/euw1/Faker Fan-EUW/live"

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    LiveClientFake.reset()
    StaticData.clear_cache()
    EnemyTeam.clear_cache()
    MetaStoreMemory.reset()
    Meta.clear_cache()

    on_exit(fn ->
      LiveClientFake.reset()
      StaticData.clear_cache()
      EnemyTeam.clear_cache()
      MetaStoreMemory.reset()
      Meta.clear_cache()
    end)
  end

  # Seite öffnen, Spectator-Spiel laden, einen Live-Client-Poll auslösen und die
  # anschließende Gegneranalyse abwarten.
  defp open_and_poll(conn, path \\ @path) do
    {:ok, view, _html} = live(conn, path)
    with_log(fn -> render_async(view, 2_000) end)
    send(view.pid, :item_advice_poll)
    with_log(fn -> render_async(view, 2_000) end)
    with_log(fn -> render_async(view, 2_000) end)
    view
  end

  test "without live client data: damage profile and threats from spectator data", %{
    conn: conn
  } do
    LiveClientFake.put_response({:error, :not_in_game})
    :ok = store_damage_matches([{"Zed", 900, 50, 50}, {"Lux", 50, 950, 0}], 5)
    view = open_and_poll(conn)

    assert has_element?(view, "#enemy-team", "ohne Live-Daten")
    assert has_element?(view, "#enemy-team-Zed", "5 Spiele")
    assert has_element?(view, "#enemy-team-Zed", "90 % körperlich")
    assert has_element?(view, "#enemy-team-MonkeyKing", "geschätzt")
    assert has_element?(view, "#enemy-team-basis", "2 aus gespeicherten Spielen, 2 geschätzt")
    assert has_element?(view, "#enemy-threat-stealth", "Wukong")
    assert has_element?(view, "#enemy-threat-stealth", "Kontrollwards")
    assert has_element?(view, "#enemy-team-tips")
    refute has_element?(view, ".enemy-fed")
    refute has_element?(view, "#enemy-team-Zed", "Lvl")
  end

  test "meta damage profiles are preferred and labelled", %{conn: conn} do
    LiveClientFake.put_response({:error, :not_in_game})
    :ok = store_damage_matches([{"Zed", 900, 50, 50}, {"Lux", 50, 950, 0}], 5)
    MetaFixtures.fill_summary(2)

    MetaFixtures.ingest_rows([
      MetaFixtures.champion_stat("Zed", "MIDDLE", 1234, 600,
        physical_share: 864.0,
        true_share: 370.0
      )
    ])

    view = open_and_poll(conn)

    assert has_element?(view, "#enemy-team-Zed", "Meta · 1.234 Spiele")
    assert has_element?(view, "#enemy-team-Zed", "70 % körperlich")
    assert has_element?(view, "#enemy-team-Lux", "5 Spiele")

    assert has_element?(
             view,
             "#enemy-team-basis",
             "1 aus der Meta (Silber/Gold), 1 aus gespeicherten Spielen"
           )

    assert has_element?(view, "#enemy-team", "Silber/Gold, Patch 16.24")
  end

  test "with live client data: fed and behind enemies", %{conn: conn} do
    view = open_and_poll(conn)

    assert has_element?(view, "#enemy-team", "inkl. Live-Werten")
    assert has_element?(view, "#enemy-team-MonkeyKing .enemy-fed", "gefüttert")
    assert has_element?(view, "#enemy-team-MonkeyKing", "Items 3.400 Gold")
    assert has_element?(view, "#enemy-team-Lux .enemy-behind", "hinten")
    assert has_element?(view, "#enemy-team-Zed", "Lvl 12 · 5/5/2")
    assert has_element?(view, "#enemy-team-tips", "Wukong ist gefüttert")
  end

  test "someone else at this PC: no live values", %{conn: conn} do
    raw = put_in(LiveClientFake.fixture(), ["activePlayer", "riotId"], "Enemy Mid#EUW")
    LiveClientFake.put_response({:ok, raw})
    view = open_and_poll(conn)

    assert has_element?(view, "#enemy-team", "ohne Live-Daten")
    refute has_element?(view, "#enemy-team-MonkeyKing", "Lvl")
  end

  test "waiting state before the first poll and no section without a game", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path)
    with_log(fn -> render_async(view, 2_000) end)
    assert has_element?(view, "#enemy-team-waiting")

    view = open_and_poll(conn, "/summoners/euw1/Offline-EUW/live")
    refute has_element?(view, "#enemy-team")
  end

  test "pct/1 rounds shares to whole percent" do
    assert EnemyTeamComponents.pct(0.676) == "68 %"
    assert EnemyTeamComponents.pct(0.0) == "0 %"
  end
end
