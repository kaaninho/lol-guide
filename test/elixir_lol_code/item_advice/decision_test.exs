defmodule ElixirLolCode.ItemAdvice.DecisionTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Insights.Row
  alias ElixirLolCode.ItemAdvice.{Advice, BuyNow, Decision, PlanStep, Purchase, Recommendation}
  alias ElixirLolCode.LiveClient.{Player, Snapshot}

  @ie 3031
  @bf 1038
  @cloak 1018
  @scimitar 3139
  @mortal 3033
  @executioner 3123
  @kraken 6672
  @shieldbow 6673
  @berserker 3006

  defp item(name, gold, opts \\ []) do
    %{
      name: name,
      gold: gold,
      base: Keyword.get(opts, :base, gold),
      finished: Keyword.get(opts, :finished, true),
      from: Keyword.get(opts, :from, []),
      into: [],
      tags: Keyword.get(opts, :tags, ["Damage"]),
      stats: %{}
    }
  end

  defp items do
    %{
      3031 => item("Klinge der Unendlichkeit", 3400, base: 1500, from: [1038, 1018]),
      1038 => item("B. F. Schwert", 1300, finished: false),
      1018 => item("Umhang der Agilität", 600, finished: false),
      3139 => item("Flinker Krummsäbel", 3200),
      3033 => item("Sterbliche Mahnung", 3000, base: 2200, from: [3123]),
      3123 => item("Ruf des Henkers", 800, finished: false),
      6672 => item("Krakentöter", 3100),
      6673 => item("Schildbogen der Unsterblichkeit", 3000),
      3006 => item("Berserkerbeinschienen", 1100, finished: false, tags: ["Boots"])
    }
  end

  defp player(champion, {k, d, a}, opts \\ []) do
    %Player{
      team: Keyword.get(opts, :team, :chaos),
      champion_id: champion,
      champion_name: champion,
      level: Keyword.get(opts, :level, 9),
      kills: k,
      deaths: d,
      assists: a,
      items: Keyword.get(opts, :items, [])
    }
  end

  defp champ(id), do: %{champion_id: id, champion_name: id}

  defp scimitar(tier \\ :strong) do
    %Recommendation{
      item_id: @scimitar,
      name: "Flinker Krummsäbel",
      need: :crowd_control,
      tier: tier,
      gold: 3200,
      cost: 3200,
      score: 1.1,
      need_value: 0.9,
      reason:
        "Viel harte Kontrolle von Warwick, Lux und Ashe – Zähigkeit/Reinigen hält dich im Kampf.",
      champions: [champ("Warwick"), champ("Lux"), champ("Ashe")]
    }
  end

  defp mortal(tier \\ :recommended) do
    %Recommendation{
      item_id: @mortal,
      name: "Sterbliche Mahnung",
      need: :anti_heal,
      tier: tier,
      gold: 3000,
      cost: 3000,
      score: 0.8,
      need_value: 0.6,
      reason: "Schwere Wunden gegen Warwick (Heilung im Kit).",
      champions: [champ("Warwick")]
    }
  end

  defp ie_row(opts \\ []) do
    games = Keyword.get(opts, :games, 22)

    %Row{
      key: @ie,
      label: "Klinge der Unendlichkeit",
      games: games,
      wins: round(games * 0.77),
      losses: games - round(games * 0.77),
      win_rate: Keyword.get(opts, :win_rate, 77.3),
      confidence: 56.0,
      low_sample: games < 3,
      metrics: %{}
    }
  end

  # Yasuo mit Krakentöter (1 Kern-Item), Gegner Warwick, Lux, Ashe.
  defp yasuo(opts \\ []) do
    me =
      player("Yasuo", Keyword.get(opts, :kda, {2, 2, 1}),
        team: :order,
        level: Keyword.get(opts, :level, 9),
        items: Keyword.get(opts, :items, [@kraken, @berserker])
      )

    enemies =
      Keyword.get(opts, :enemies, [
        player("Warwick", {2, 1, 0}),
        player("Lux", {1, 2, 3}),
        player("Ashe", {2, 2, 1})
      ])

    snapshot = %Snapshot{
      me: me,
      enemies: enemies,
      allies: [],
      current_gold: Keyword.get(opts, :gold, 1104),
      game_time: 900.0
    }

    advice = %Advice{
      champion_id: "Yasuo",
      champion_name: "Yasuo",
      owned_finished: Keyword.get(opts, :owned_finished, [@kraken]),
      next_item: Keyword.get(opts, :next_item, ie_row()),
      next_tier: Keyword.get(opts, :next_tier, :standard),
      basis: :win_rate,
      champion_games: 57,
      follow_up: Keyword.get(opts, :follow_up),
      situational: Keyword.get(opts, :situational, [scimitar(), mortal()]),
      gold: snapshot.current_gold
    }

    {advice, snapshot}
  end

  defp decide({advice, snapshot}), do: Decision.decide(advice, snapshot, items())

  describe "the Yasuo scenario from the live game" do
    test "normal case: the standard item wins, the strongest answer comes next" do
      advice = decide(yasuo())

      assert %BuyNow{item_id: @ie, source: :standard, mode: :standard, tier: :standard} =
               advice.decision

      assert advice.decision.reason ==
               "Klinge der Unendlichkeit (dein Standard, 77 % in 22 Spielen) – danach " <>
                 "Flinker Krummsäbel gegen viel harte Kontrolle von Warwick und Lux."

      assert advice.decision.situation == []
      assert advice.decision.instead_of == nil
      assert %PlanStep{item_id: @scimitar, source: :situational} = advice.decision.then

      assert Enum.map(advice.decision.plan, & &1.item_id) == [@ie, @scimitar, @mortal]

      # vor dem 2. Kern-Item höchstens „Empfohlen“
      assert [%{item_id: @scimitar, tier: :recommended}, %{item_id: @mortal, tier: :recommended}] =
               advice.situational

      # 1.104 Gold: der Umhang passt, das B. F. Schwert nicht
      assert advice.decision.parts == [
               %Purchase{item_id: @cloak, name: "Umhang der Agilität", cost: 600}
             ]

      assert advice.decision.purchase_line ==
               "Du hast 1.104 Gold – kauf jetzt Umhang der Agilität für 600 Gold."

      assert advice.decision.cost == 3400
    end

    test "acute case: fed CC sources and own deaths move the answer ahead, with reasons" do
      advice =
        decide(
          yasuo(
            kda: {1, 4, 1},
            enemies: [
              player("Warwick", {5, 1, 2}),
              player("Lux", {4, 1, 6}),
              player("Ashe", {0, 2, 3})
            ]
          )
        )

      assert %BuyNow{item_id: @scimitar, source: :situational, mode: :acute, tier: :strong} =
               advice.decision

      assert advice.decision.reason ==
               "Statt Klinge der Unendlichkeit zuerst Flinker Krummsäbel gegen viel harte " <>
                 "Kontrolle von Warwick und Lux: Warwick und Lux haben zusammen 9 Kills, " <>
                 "du bist 4× gestorben."

      assert advice.decision.situation == [
               "Warwick und Lux haben zusammen 9 Kills",
               "du bist 4× gestorben"
             ]

      assert advice.decision.instead_of == %{item_id: @ie, name: "Klinge der Unendlichkeit"}
      assert Enum.map(advice.decision.plan, & &1.item_id) == [@scimitar, @ie, @mortal]

      # akute Lage: die Stufe bleibt „Sehr stark“
      assert %{tier: :strong} = Enum.find(advice.situational, &(&1.item_id == @scimitar))
    end
  end

  describe "acute situation" do
    test "level and item leads of a threat source count" do
      {advice, snapshot} = yasuo()

      ahead = %{
        snapshot
        | enemies: [
            player("Warwick", {1, 1, 0}, level: 12, items: [@shieldbow, @ie]),
            player("Lux", {0, 0, 0})
          ]
      }

      assert Decision.situation(scimitar(), ahead, items()) == [
               "Warwick ist 3 Level vor dir",
               "Warwick hat 2.200 Gold mehr in Items als du"
             ]

      # eigene Tode zählen nur für Defensiv-/Antwort-Items
      dying = %{snapshot | me: %{snapshot.me | deaths: 5}}
      assert Decision.situation(scimitar(), dying, items()) == ["du bist 5× gestorben"]

      pen = %{scimitar() | need: :armor_pen}
      assert Decision.situation(pen, dying, items()) == []

      assert %{decision: %{mode: :acute}} = Decision.decide(advice, ahead, items())
    end

    test "a single fed source: kills clearly above deaths" do
      {_advice, snapshot} = yasuo()
      fed = %{snapshot | enemies: [player("Warwick", {6, 2, 0})]}
      even = %{snapshot | enemies: [player("Warwick", {6, 4, 0})]}

      assert Decision.situation(mortal(), fed, items()) == ["Warwick hat 6 Kills"]
      assert Decision.situation(mortal(), even, items()) == []
    end

    test "an optional answer never moves ahead" do
      advice =
        decide(
          yasuo(
            kda: {0, 6, 0},
            situational: [%{scimitar() | tier: :optional}]
          )
        )

      assert %{mode: :standard, item_id: @ie} = advice.decision
    end
  end

  describe "tier cap" do
    test "from the 2nd core item on a strong answer stays strong (boots do not count)" do
      advice = decide(yasuo(owned_finished: [@kraken, @shieldbow]))
      assert [%{tier: :strong} | _] = advice.situational

      assert Decision.core_items([@kraken, @berserker], items()) == 1
    end

    test "damage answers are not capped" do
      pen = %{scimitar() | need: :armor_pen}
      advice = decide(yasuo(situational: [pen]))
      assert [%{tier: :strong}] = advice.situational
    end
  end

  describe "other cases" do
    test "a too uncertain standard item yields to a recommended answer" do
      advice = decide(yasuo(next_item: ie_row(games: 1, win_rate: 100.0), next_tier: :tentative))

      assert %{mode: :thin, item_id: @scimitar, tier: :recommended} = advice.decision

      assert advice.decision.reason ==
               "Zuerst Flinker Krummsäbel gegen viel harte Kontrolle von Warwick und Lux – " <>
                 "für Klinge der Unendlichkeit gibt es erst 1 Spiel mit diesem Anfang."
    end

    test "without a standard item the strongest answer is the pick" do
      advice = decide(yasuo(next_item: nil, next_tier: nil))

      assert %{mode: :no_standard, item_id: @scimitar, instead_of: nil} = advice.decision
      assert Enum.map(advice.decision.plan, & &1.item_id) == [@scimitar, @mortal]
    end

    test "nothing at all: no decision" do
      advice = decide(yasuo(next_item: nil, next_tier: nil, situational: []))
      assert advice.decision == nil
    end

    test "the standard item that also answers the enemy team says so" do
      ie_answer = %{mortal() | item_id: @ie, name: "Klinge der Unendlichkeit"}
      advice = decide(yasuo(situational: [ie_answer, scimitar()]))

      assert advice.decision.reason ==
               "Klinge der Unendlichkeit (dein Standard, 77 % in 22 Spielen) – passt auch zu " <>
                 "diesem Gegnerteam – danach Flinker Krummsäbel gegen viel harte Kontrolle " <>
                 "von Warwick und Lux."
    end
  end

  describe "plan" do
    test "no duplicates, nothing owned, one anti-heal item, no component of a plan item" do
      follow_up = %{ie_row() | key: @scimitar, label: "Flinker Krummsäbel"}
      executioner = %{mortal() | item_id: @executioner, name: "Ruf des Henkers", need: :burst}

      advice =
        decide(
          yasuo(
            follow_up: follow_up,
            situational: [scimitar(), mortal(), executioner]
          )
        )

      assert Enum.map(advice.decision.plan, & &1.item_id) == [@ie, @scimitar, @mortal]

      owned = decide(yasuo(follow_up: %{ie_row() | key: @kraken, label: "Krakentöter"}))
      refute Enum.any?(owned.decision.plan, &(&1.item_id == @kraken))

      component = decide(yasuo(follow_up: %{ie_row() | key: @bf, label: "B. F. Schwert"}))
      refute Enum.any?(component.decision.plan, &(&1.item_id == @bf))
    end

    test "the standard follow-up comes after the first answer" do
      follow_up = %{ie_row() | key: @shieldbow, label: "Schildbogen der Unsterblichkeit"}
      advice = decide(yasuo(follow_up: follow_up))

      assert [
               %PlanStep{item_id: @ie, source: :standard},
               %PlanStep{item_id: @scimitar, source: :situational},
               %PlanStep{item_id: @shieldbow, source: :standard}
             ] = advice.decision.plan
    end
  end

  describe "purchase line" do
    test "enough gold: the whole item" do
      advice = decide(yasuo(gold: 3500))

      assert %{complete_now?: true, parts: [], cost: 3400} = advice.decision

      assert advice.decision.purchase_line ==
               "Du hast 3.500 Gold – kauf jetzt Klinge der Unendlichkeit komplett für 3.400 Gold."
    end

    test "not enough for any part: how much is missing" do
      advice = decide(yasuo(gold: 500))

      assert %{complete_now?: false, parts: []} = advice.decision
      assert advice.decision.purchase_line == "Noch 2.900 Gold bis Klinge der Unendlichkeit."
    end

    test "own components are credited" do
      advice = decide(yasuo(gold: 1400, items: [@kraken, @berserker, @bf]))

      assert advice.decision.cost == 2100

      assert advice.decision.purchase_line ==
               "Du hast 1.400 Gold – kauf jetzt Umhang der Agilität für 600 Gold."
    end
  end

  test "without me the advice stays as it is" do
    {advice, snapshot} = yasuo()
    assert Decision.decide(advice, %{snapshot | me: nil}, items()) == advice
  end
end
