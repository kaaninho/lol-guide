defmodule ElixirLolCode.ChampSelect.DraftTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.ChampSelect.{Draft, DraftBonus, Session}
  alias ElixirLolCode.Meta.DamageShare

  # Wie `StaticData.champions/1`: Data-Dragon-ID → Name, Tags, Riot-Einstufung.
  @champions %{
    "Ahri" => %{name: "Ahri", tags: ["Mage", "Assassin"], attack: 3, magic: 8},
    "Chogath" => %{name: "Cho'Gath", tags: ["Tank", "Mage"], attack: 3, magic: 7},
    "Garen" => %{name: "Garen", tags: ["Fighter", "Tank"], attack: 7, magic: 1},
    "Jinx" => %{name: "Jinx", tags: ["Marksman"], attack: 9, magic: 4},
    "LeeSin" => %{name: "Lee Sin", tags: ["Fighter", "Assassin"], attack: 8, magic: 3},
    "Lux" => %{name: "Lux", tags: ["Mage", "Support"], attack: 2, magic: 9},
    "Malphite" => %{name: "Malphite", tags: ["Tank", "Mage"], attack: 5, magic: 7},
    "Ornn" => %{name: "Ornn", tags: ["Tank"], attack: 5, magic: 3},
    "Talon" => %{name: "Talon", tags: ["Assassin"], attack: 9, magic: 1},
    "Vayne" => %{name: "Vayne", tags: ["Marksman", "Assassin"], attack: 10, magic: 1},
    "Zed" => %{name: "Zed", tags: ["Assassin"], attack: 9, magic: 1},
    "Yasuo" => %{name: "Yasuo", tags: ["Fighter", "Assassin"], attack: 8, magic: 4},
    "Kaisa" => %{name: "Kai'Sa", tags: ["Marksman"], attack: 8, magic: 5}
  }

  defp session(allies, enemies \\ []) do
    %Session{
      allies:
        Enum.map(allies, fn
          {:hover, champion} -> %{champion: nil, intent: champion, role: nil}
          champion -> %{champion: champion, intent: nil, role: nil}
        end),
      enemies: Enum.map(enemies, &%{champion: &1, role: nil})
    }
  end

  defp context(session, profiles \\ %{}),
    do: Draft.context(session, %{champions: @champions, profiles: profiles})

  defp texts(%DraftBonus{reasons: reasons}), do: Enum.map(reasons, & &1.text)

  describe "damage mix" do
    test "an AD-only team gets a bonus for magic damage – hovers count as allies" do
      context = context(session(["Zed", {:hover, "Jinx"}]))

      assert %DraftBonus{points: 3, capped?: false} = lux = Draft.bonus(context, "Lux")
      assert texts(lux) == ["Dein Team hat bisher nur AD-Schaden – Lux bringt Magieschaden (+3)"]

      # Zweiter AD-Champion: bei nur 2 Verbündeten noch kein Abschlag.
      assert Draft.bonus(context, "Talon") == %DraftBonus{}
    end

    test "an AP-only team gets a bonus for AD" do
      bonus = Draft.bonus(context(session(["Lux", "Ahri"])), "Zed")
      assert bonus.points == 3

      assert texts(bonus) == [
               "Dein Team hat bisher nur Magieschaden – Zed bringt AD-Schaden (+3)"
             ]
    end

    test "one known ally is not enough, mixed allies break 'only'" do
      assert Draft.bonus(context(session(["Zed"])), "Lux").points == 0
      assert Draft.bonus(context(session(["Zed", "Lux"])), "Ahri").points == 0
    end

    test "three one-sided allies make a fourth of the same type worse" do
      bonus = Draft.bonus(context(session(["Zed", "Jinx", "Talon"])), "Yasuo")

      assert bonus.points == -2

      assert texts(bonus) == [
               "Mit Yasuo macht dein Team nur AD – die Gegner kaufen einfach Rüstung (−2)"
             ]
    end

    test "meta damage profiles win over Riot's rating (from 30 games on)" do
      # Kai'Sa laut Data Dragon AD; Meta-Profil sagt überwiegend magisch.
      ap_kaisa = %DamageShare{champion: "Kaisa", physical: 0.3, magic: 0.65, games: 40}
      context = context(session(["Zed", "Jinx"]), %{"kaisa" => ap_kaisa})
      assert Draft.damage(context, "Kaisa") == :ap
      assert Draft.bonus(context, "Kaisa").points == 3

      thin = context(session(["Zed", "Jinx"]), %{"kaisa" => %{ap_kaisa | games: 29}})
      assert Draft.damage(thin, "Kaisa") == :ad
      assert Draft.damage(thin, "Unbekannt") == nil
    end
  end

  describe "frontline and crowd control" do
    test "from three allies on: missing tank and missing hard CC" do
      # Zed (AD), Lux (AP, harte Kontrolle!) → CC vorhanden; Ahri; kein Tank.
      context = context(session(["Zed", "Lux", "Ahri"]))
      bonus = Draft.bonus(context, "Garen")

      assert bonus.points == 2

      assert texts(bonus) == [
               "Deinem Team fehlt noch eine Frontline – Garen kann vorne stehen (+2)"
             ]

      no_cc = context(session(["Zed", "Ahri", "Jinx"]))
      bonus = Draft.bonus(no_cc, "Malphite")

      assert Enum.map(bonus.reasons, & &1.kind) |> Enum.sort() == [:crowd_control, :frontline]
      assert "Deinem Team fehlt harte Kontrolle – Malphite bringt Engage/CC (+2)" in texts(bonus)
      assert bonus.points == 4
    end

    test "two allies are too early, a tank ally is enough" do
      assert Draft.bonus(context(session(["Zed", "Ahri"])), "Ornn").points == 0
      # Garen ist Tank, Lux bringt harte Kontrolle.
      assert Draft.bonus(context(session(["Zed", "Lux", "Garen"])), "Ornn").points == 0
    end
  end

  describe "enemy team" do
    test "two enemy tanks favour percent/true damage champions" do
      context = context(session([], ["Ornn", "Malphite", "Zed"]))
      bonus = Draft.bonus(context, "Vayne")

      assert bonus.points == 2

      assert texts(bonus) == [
               "Gegner haben 2 Tanks (Ornn, Malphite) – Vayne macht Prozent-/True-Damage (+2)"
             ]

      assert Draft.bonus(context(session([], ["Ornn", "Zed"])), "Vayne").points == 0
      assert Draft.bonus(context, "Lux").points == 0
    end

    test "two enemy assassins favour sturdy picks (main class tank or fighter)" do
      context = context(session([], ["Zed", "Talon"]))

      assert %DraftBonus{points: 1} = garen = Draft.bonus(context, "Garen")

      assert texts(garen) == [
               "Gegner haben 2 Assassinen (Zed, Talon) – Garen ist schwer zu bursten (+1)"
             ]

      assert Draft.bonus(context, "Ahri").points == 0
    end
  end

  test "the sum is capped so the matchup stays dominant" do
    # Nur AD, kein Tank, keine harte Kontrolle → Cho'Gath: +3 (AP) +2 (Tank) +2 (CC) = 7.
    bonus = Draft.bonus(context(session(["Zed", "Jinx", "Talon"])), "Chogath")

    assert bonus.raw == 7
    assert bonus.points == Draft.params().cap
    assert bonus.capped?
    assert [%{kind: :damage_mix, points: 3} | _] = bonus.reasons
    assert length(bonus.reasons) == 3
  end

  test "no context, no adjustment; names come from the champion data" do
    assert Draft.bonus(nil, "Lux") == %DraftBonus{}

    context = context(session(["Zed", "Jinx"]))
    assert hd(texts(Draft.bonus(context, "Chogath"))) =~ "Cho'Gath bringt Magieschaden"
  end
end
