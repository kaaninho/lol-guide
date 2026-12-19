defmodule ElixirLolCodeWeb.ProfileLiveTest do
  # Die Profilseite trackt/synchronisiert Spieler (globaler MatchStoreMemory) → nicht async.
  use ElixirLolCodeWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ElixirLolCode.SyncTestHelpers

  setup do
    reset_sync!()
    on_exit(&reset_sync!/0)
    :ok
  end

  alias ElixirLolCodeWeb.{DDragon, ProfileLive, SummonerPath}

  describe "profile page" do
    test "shows loading state, then the profile", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/summoners/euw1/Faker Fan-EUW")
      assert html =~ "profile-loading"

      html = render_async(view)
      assert html =~ "Faker Fan"
      assert html =~ "#EUW"
      assert html =~ "Stufe 312"
      assert html =~ "Ranked Solo/Duo"
      assert html =~ "Gold II"
      assert html =~ "67 LP"
      assert html =~ "Siegesserie"
      assert html =~ "Ahri"
      assert html =~ "Lux"
      assert html =~ "Sieg"
      assert html =~ "Niederlage"
      assert html =~ "Remake"
      assert html =~ "/img/profileicon/4568.png"
      # Bild-Version aus dem neuesten Match (Fixture: gameVersion 16.24.1)
      assert html =~ "/cdn/16.24.1/img/champion/Ahri.png"
      assert html =~ "/img/item/3157.png"
      assert has_element?(view, "#match-EUW1_7000000002")

      # Link zur Spielauswertung nur für Solo/Duo-Spiele ohne Remake.
      assert has_element?(
               view,
               ~s|#review-link-EUW1_7000000002[href="/summoners/euw1/Faker%20Fan-EUW/games/EUW1_7000000002"]|,
               "Auswertung"
             )

      refute has_element?(view, "#review-link-EUW1_7000000003")
    end

    test "riot ids containing dashes are split on the last dash", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/summoners/euw1/Foo-Bar-EUW")
      html = render_async(view)
      assert html =~ "Foo-Bar"
      assert html =~ "#EUW"
    end

    for {slug, platform, message} <- [
          {"Missing-EUW", "euw1", "Beschwörer nicht gefunden"},
          {"Limited-EUW", "euw1", "Zu viele Anfragen"},
          {"Broken-EUW", "euw1", "Etwas ist schiefgelaufen"},
          {"ab-EUW", "euw1", "Ungültige Riot-ID"},
          {"Faker Fan-EUW", "moon1", "Unbekannter Server"}
        ] do
      test "error state for #{slug} on #{platform}", %{conn: conn} do
        {:ok, view, _html} = live(conn, ~p"/summoners/#{unquote(platform)}/#{unquote(slug)}")
        html = render_async(view)
        assert html =~ "profile-error"
        assert html =~ unquote(message)
      end
    end
  end

  describe "helpers" do
    test "relative_time/2" do
      now = ~U[2026-01-01 12:00:00Z]
      assert ProfileLive.relative_time(~U[2026-01-01 11:59:30Z], now) == "gerade eben"
      assert ProfileLive.relative_time(~U[2026-01-01 11:55:00Z], now) == "vor 5 Minuten"
      assert ProfileLive.relative_time(~U[2026-01-01 09:00:00Z], now) == "vor 3 Stunden"
      assert ProfileLive.relative_time(~U[2025-12-31 12:00:00Z], now) == "vor 1 Tag"
      assert ProfileLive.relative_time(nil, now) == ""
    end

    test "SummonerPath round trip" do
      assert SummonerPath.to_slug("Foo-Bar # EUW") == {:ok, "Foo-Bar-EUW"}
      assert SummonerPath.to_slug("NoTag") == :error
      assert SummonerPath.from_slug("Foo-Bar-EUW") == "Foo-Bar#EUW"
    end

    test "DDragon urls" do
      assert DDragon.version_from_game_version("14.3.567.1234") == "14.3.1"
      assert DDragon.version_from_game_version(nil) == "15.24.1"
      assert DDragon.version_from_game_version("garbage") == "15.24.1"

      assert DDragon.item_icon_url("15.24.1", 3157) ==
               "https://ddragon.leagueoflegends.com/cdn/15.24.1/img/item/3157.png"

      assert DDragon.item_icon_url("15.24.1", 0) == nil
      assert DDragon.champion_icon_url("15.24.1", "Ahri") =~ "/cdn/15.24.1/img/champion/Ahri.png"
    end
  end
end
