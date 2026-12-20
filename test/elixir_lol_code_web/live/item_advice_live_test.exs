defmodule ElixirLolCodeWeb.ItemAdviceLiveTest do
  # Globale Fakes (LiveClient, Memory-Stores, StaticData-Cache) → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog

  alias ElixirLolCode.Adapters.{
    BuildStoreMemory,
    LiveClientFake,
    MatchStoreMemory,
    MetaStoreMemory
  }

  alias ElixirLolCode.{Meta, MetaFixtures}
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.StaticData
  alias ElixirLolCodeWeb.ItemAdviceComponents

  @path "/summoners/euw1/Faker Fan-EUW/live"

  setup do
    MatchStoreMemory.reset()
    BuildStoreMemory.reset()
    LiveClientFake.reset()
    StaticData.clear_cache()
    MetaStoreMemory.reset()
    Meta.clear_cache()

    on_exit(fn ->
      LiveClientFake.reset()
      StaticData.clear_cache()
      MetaStoreMemory.reset()
      Meta.clear_cache()
    end)
  end

  defp store_builds do
    builds =
      for n <- 1..3 do
        %PlayerBuild{
          match_id: "EUW1_#{n}",
          puuid: "PUUID-ME",
          champion_name: "Ahri",
          win: true,
          patch: "16.24",
          item_purchases: [6655, 4645, 3089]
        }
      end

    :ok = BuildStoreMemory.store_builds(builds)
  end

  # Seite öffnen, Spectator-Spiel laden, dann einen Poll auslösen und abwarten.
  defp open_and_poll(conn) do
    {:ok, view, _html} = live(conn, @path)
    with_log(fn -> render_async(view, 2_000) end)
    send(view.pid, :item_advice_poll)
    with_log(fn -> render_async(view, 2_000) end)
    view
  end

  test "shows the next item, what to buy now and the hints", %{conn: conn} do
    store_builds()
    view = open_and_poll(conn)

    assert has_element?(view, "#item-advice-gold", "1.300 Gold")
    assert has_element?(view, "#item-advice-next", "Rabadons Todeshaube")
    assert has_element?(view, "#item-advice-next", "3 Spiele")
    assert has_element?(view, "#item-advice-origin", "aus deinen Spielen")
    assert has_element?(view, ~s|#item-advice-next img[src$="/img/item/3089.png"]|)
    assert has_element?(view, ~s|#item-advice-next [data-tier-badge="standard"]|, "Standard-Kauf")

    # Begründung: Anteil/Winrate, Kaufpfad, eigene Komponente
    assert has_element?(
             view,
             "#item-advice-reasons li",
             "In allen 3 deiner Ahri-Spiele mit diesem Anfang als 3. Item gekauft"
           )

    assert has_element?(
             view,
             "#item-advice-reasons li",
             "Ludens Begleiter → Schattenflamme → Rabadons Todeshaube"
           )

    assert has_element?(
             view,
             "#item-advice-reasons li",
             "Du hast schon Unnötig großer Stab – noch 2.400 Gold."
           )

    assert has_element?(
             view,
             "#item-advice-buy-now",
             "Mit 1.300 Gold: Explosionszauberstab (850)"
           )

    assert has_element?(view, "#item-advice-buy-now", "kostet dich noch 2.400 Gold")
    assert has_element?(view, "#item-hint-anti_heal", "Anti-Heilung: Vergessenheitskugel (800)")

    # situativ: Morellonomicon gegen die Lebensraub-Items, mit Begründung und Champion-Icons
    # genau ein „Kauf jetzt“ oben: Standard gewinnt, stärkste Antwort danach, Teilkauf, Plan
    assert has_element?(view, "#item-advice-decision", "Kauf jetzt")
    assert view |> render() |> String.split("Kauf jetzt") |> length() == 2
    assert has_element?(view, ~s|#item-advice-decision[data-mode="standard"]|)
    assert has_element?(view, ~s|#item-advice-decision img[src$="/img/item/3089.png"]|)
    assert has_element?(view, ~s|#item-advice-decision [data-tier-badge="standard"]|)

    assert has_element?(
             view,
             "#item-advice-decision-reason",
             "Rabadons Todeshaube (dein Standard, 100 % in 3 Spielen) – danach Morellonomicon " <>
               "gegen die Heilung von Naafiri und Wukong."
           )

    assert has_element?(
             view,
             "#item-advice-decision-purchase",
             "Du hast 1.300 Gold – kauf jetzt Explosionszauberstab für 850 Gold."
           )

    assert has_element?(view, "#item-advice-decision-plan", "Plan:")
    assert has_element?(view, ~s|#item-advice-decision-plan-3089[data-source="standard"]|)
    assert has_element?(view, ~s|#item-advice-decision-plan-3165[data-source="situational"]|)
    assert has_element?(view, ~s|#item-advice-decision-plan-3165 img[src$="/img/item/3165.png"]|)

    # darunter: Kaufpfad im Detail und weitere Antworten (aufklappbar, keine zweite Hauptempfehlung)
    assert has_element?(view, "details#item-advice-path", "Kaufpfad im Detail")

    assert has_element?(
             view,
             "details#item-advice-answers[open]",
             "Weitere Antworten auf das Gegnerteam"
           )

    refute has_element?(view, "#item-advice-live", "Situativ empfohlen")
    refute has_element?(view, "#item-advice-situational-3089")
    assert has_element?(view, "#item-advice-situational-3165", "Morellonomicon")
    assert has_element?(view, "#item-advice-situational-3165", "noch 2.600 Gold")

    assert has_element?(
             view,
             "#item-advice-situational-3165",
             "Schwere Wunden gegen Naafiri und Wukong (Lebensraub-Items"
           )

    assert has_element?(
             view,
             ~s|#item-advice-situational-3165 img[src$="/img/champion/MonkeyKing.png"]|
           )

    assert has_element?(view, "#item-advice-situational-3157", "Burst von Zed")

    # Stufen-Badge je situativer Empfehlung, Bild links
    assert has_element?(view, ~s|#item-advice-situational-3165[data-tier] [data-tier-badge]|)
    assert has_element?(view, ~s|#item-advice-situational-3165 img[src$="/img/item/3165.png"]|)

    for {tier, label} <- [
          strong: "Sehr stark empfohlen",
          recommended: "Empfohlen",
          optional: "Kann man machen"
        ] do
      assert ItemAdviceComponents.tier_label(tier) == label
    end

    assert has_element?(view, "#item-hint-anti_heal", "Wukong und Naafiri (Lebensraub-Items)")
  end

  test "without own games the meta core paths recommend the next item", %{conn: conn} do
    MetaFixtures.fill_summary(2)

    MetaFixtures.ingest_rows([
      MetaFixtures.build_stat("Ahri", "MIDDLE", :core, "6655-4645-3089", 300, 160),
      MetaFixtures.build_stat("Ahri", "MIDDLE", :keystone, "8112", 400, 210)
    ])

    view = open_and_poll(conn)

    assert has_element?(view, "#item-advice-next", "Rabadons Todeshaube")
    assert has_element?(view, "#item-advice-next", "300 Spiele")

    assert has_element?(
             view,
             "#item-advice-reasons li",
             "Häufigstes 3. Item im Meta (Silber/Gold): 100 % der 300 Spiele mit diesem Anfang"
           )

    assert has_element?(
             view,
             "#item-advice-origin",
             "Meta Silber/Gold · Patch 16.24 · 400 Spiele"
           )
  end

  test "without own games there is no recommendation but the hints stay", %{conn: conn} do
    view = open_and_poll(conn)

    assert has_element?(view, "#item-advice-no-data", "Ahri")
    refute has_element?(view, "#item-advice-buy-now")

    # ohne Kaufpfad entscheidet die stärkste Antwort auf das Gegnerteam
    assert has_element?(view, ~s|#item-advice-decision[data-mode="no_standard"]|)
    assert has_element?(view, "#item-advice-decision-reason", "noch keinen Kaufpfad")
    assert has_element?(view, "#item-hint-anti_heal")
  end

  test "no game on this PC", %{conn: conn} do
    LiveClientFake.put_response({:error, :not_in_game})
    view = open_and_poll(conn)

    assert has_element?(
             view,
             "#item-advice-not-in-game",
             "Live-Daten erst sichtbar, wenn das Spiel auf diesem PC läuft."
           )

    refute has_element?(view, "#item-advice-live")
  end

  test "someone else is playing on this PC", %{conn: conn} do
    store_builds()
    raw = put_in(LiveClientFake.fixture(), ["activePlayer", "riotId"], "Enemy Mid#EUW")
    LiveClientFake.put_response({:ok, raw})
    view = open_and_poll(conn)

    assert has_element?(view, "#item-advice-other-player", "Enemy Mid#EUW")
    refute has_element?(view, "#item-advice-live")
  end

  test "unreadable live data shows an error state", %{conn: conn} do
    LiveClientFake.put_response({:error, {:http_error, 500}})
    view = open_and_poll(conn)
    assert has_element?(view, "#item-advice-error")
  end

  test "no section when the summoner is not in a game", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/summoners/euw1/Offline-EUW/live")
    with_log(fn -> render_async(view, 2_000) end)
    send(view.pid, :item_advice_poll)
    render(view)

    refute has_element?(view, "#item-advice")
  end

  test "gold/1 formats thousands with dots" do
    assert ItemAdviceComponents.gold(850) == "850"
    assert ItemAdviceComponents.gold(1300) == "1.300"
    assert ItemAdviceComponents.gold(1_234_567) == "1.234.567"
    assert ItemAdviceComponents.gold(nil) == "–"
  end
end
