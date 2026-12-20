defmodule ElixirLolCode.ItemAdvice.Decision do
  @moduledoc """
  Functional Core: aus „Nächstes Item“ (Kaufpfad) und „Situativ empfohlen“ (Gegnerteam)
  wird EINE Entscheidung „Kauf jetzt“ (`ItemAdvice.BuyNow`) samt Plan der nächsten
  #{3} Käufe. Nur reine Funktionen; alles kommt aus dem schon berechneten `Advice`, dem
  Live-Snapshot (nur per Tab sichtbare Infos: Items, Level, K/D/A) und dem Item-Katalog.

  ## 1. Akute Lage (je situativer Empfehlung)

  Quelle der Bedrohung = die Gegner, die die Empfehlung nennt (`Recommendation.champions`).
  Fakten, jeder einzelne macht die Lage akut:

  | Fakt | Schwelle | Text |
  |---|---|---|
  | Kills der Quellen zusammen (mind. zwei Quellen) | ≥ #{8} und ≥ ihre Tode + #{3} | „Warwick und Lux haben zusammen 9 Kills“ |
  | ein einzelner Quellen-Gegner | ≥ #{5} Kills und ≥ seine Tode + #{3} | „Warwick hat 6 Kills“ |
  | Level-Vorsprung eines Quellen-Gegners vor dir | ≥ #{2} | „Warwick ist 2 Level vor dir“ |
  | Item-Gold-Vorsprung eines Quellen-Gegners vor dir | ≥ #{1500} | „Lux hat 1.800 Gold mehr in Items als du“ |
  | eigene Tode (nur Defensiv-/Antwort-Items) | ≥ #{4} | „du bist 4× gestorben“ |

  Defensiv-/Antwort-Items = Haupt-Bedarf `:anti_heal`, `:burst`, `:armor`, `:magic_resist`
  oder `:crowd_control` (Durchdringung und Prozent-Schaden zählen als Schadens-Items).
  Eigene Tode im Vergleich zum Ø der eigenen Spiele kennt der Live-Client nicht – daher die
  feste Schwelle.

  ## 2. Ehrlichere Stufen (Deckel)

  Vor dem #{2}. Kern-Item (fertige Items ohne Stiefel) ist eine Defensiv-/Antwort-Empfehlung
  höchstens `:recommended` („Empfohlen“) – außer die Lage ist für sie akut, dann bleibt
  `:strong`. `Advice.situational` trägt danach die gedeckelten Stufen.

  ## 3. Entscheidung (`BuyNow.mode`)

  1. Kein Kaufpfad-Item → stärkste situative Empfehlung (`:no_standard`).
  2. Eine situative Empfehlung (Stufe mind. „Empfohlen“, nicht das Standard-Item) mit
     akuter Lage → sie rückt vor (`:acute`), Begründung nennt die Lage:
     „Statt Klinge der Unendlichkeit zuerst Merkurs Krummsäbel gegen viel harte Kontrolle
     von Warwick und Lux: Warwick und Lux haben zusammen 9 Kills, du bist 4× gestorben.“
  3. Standard zu unsicher (`next_tier: :tentative` und weniger als #{3} Spiele) und eine
     situative Empfehlung mit mind. „Empfohlen“ → sie gewinnt (`:thin`).
  4. Sonst gewinnt der Standard (`:standard`), die stärkste situative Empfehlung wird als
     „danach“ angehängt: „Klinge der Unendlichkeit (dein Standard, 77 % in 22 Spielen) –
     danach Merkurs Krummsäbel gegen viel harte Kontrolle von Warwick und Lux.“

  ## 4. Plan

  Reihenfolge der Kandidaten: gewähltes Item, „danach“, Standard-Folge-Item
  (`Advice.follow_up`), übrige situative Empfehlungen. Übersprungen werden: schon
  besessene Items, Doppelte, ein zweites Anti-Heil-Item (`Core.anti_heal_items/0`),
  zweite Stiefel und Items, die Komponente eines anderen Plan-Items sind (oder
  umgekehrt). Höchstens #{3} Schritte.

  ## 5. Teilkauf

  Kaufpfad des gewählten Items (`Core.purchase_plan/4`) gegen das aktuelle Gold:
  „Du hast 3.400 Gold – kauf jetzt Klinge der Unendlichkeit komplett für 3.400 Gold.“,
  „Du hast 1.300 Gold – kauf jetzt B. F. Schwert für 1.300 Gold.“ oder
  „Noch 2.296 Gold bis Klinge der Unendlichkeit.“
  """

  alias ElixirLolCode.EnemyTeam.Core, as: EnemyTeamCore
  alias ElixirLolCode.Insights.Row
  alias ElixirLolCode.ItemAdvice.{Advice, BuyNow, Core, PlanStep, Recommendation}
  alias ElixirLolCode.LiveClient.{Player, Snapshot}

  # Akute Lage (siehe Moduldoku, Abschnitt 1).
  @team_kills 8
  @fed_kills 5
  @kill_margin 3
  @level_lead 2
  @item_lead 1500
  @acute_deaths 4

  # Stufen-Deckel (Abschnitt 2): ab so vielen Kern-Items darf eine Antwort „Sehr stark“ sein.
  @strong_from_core_items 2

  # Standard zu unsicher (Abschnitt 3).
  @thin_games 3

  @plan_size 3
  @answer_needs [:anti_heal, :burst, :armor, :magic_resist, :crowd_control]
  @max_names 2

  @doc "Bedarfe, deren Items als Defensiv-/Antwort-Items gelten (Stufen-Deckel, eigene Tode)."
  @spec answer_needs() :: [atom()]
  def answer_needs, do: @answer_needs

  @doc """
  Ergänzt `advice` um `decision` (`BuyNow`) und deckelt die Stufen in `situational`.
  Ohne `snapshot.me` bleibt `advice` unverändert.
  """
  @spec decide(Advice.t(), Snapshot.t(), map()) :: Advice.t()
  def decide(%Advice{} = advice, %Snapshot{me: %Player{} = me} = snapshot, items) do
    core_items = core_items(advice.owned_finished, items)

    facts =
      Map.new(advice.situational, fn rec -> {rec.item_id, situation(rec, snapshot, items)} end)

    situational =
      Enum.map(advice.situational, &cap(&1, core_items, Map.fetch!(facts, &1.item_id)))

    advice = %{advice | situational: situational}
    %{advice | decision: choose(advice, facts, me, snapshot.current_gold, items)}
  end

  def decide(%Advice{} = advice, _snapshot, _items), do: advice

  # ---------------------------------------------------------------------------
  # 1. Akute Lage
  # ---------------------------------------------------------------------------

  @doc """
  Fakten der akuten Lage für eine situative Empfehlung (deutsche Satzteile, siehe
  Moduldoku), `[]` = keine akute Lage.
  """
  @spec situation(Recommendation.t(), Snapshot.t(), map()) :: [String.t()]
  def situation(%Recommendation{} = rec, %Snapshot{me: %Player{} = me, enemies: enemies}, items) do
    ids = Enum.map(rec.champions, & &1.champion_id)

    sources =
      ids
      |> Enum.map(fn id -> Enum.find(enemies, &(&1.champion_id == id)) end)
      |> Enum.reject(&is_nil/1)

    [
      kills_fact(sources),
      level_fact(sources, me),
      item_fact(sources, me, items),
      deaths_fact(rec.need, me)
    ]
    |> Enum.reject(&is_nil/1)
  end

  def situation(_rec, _snapshot, _items), do: []

  defp kills_fact(sources) do
    total = Enum.sum_by(sources, & &1.kills)
    deaths = Enum.sum_by(sources, & &1.deaths)
    fed = Enum.filter(sources, &(&1.kills >= @fed_kills and &1.kills >= &1.deaths + @kill_margin))

    cond do
      length(sources) > 1 and total >= @team_kills and total >= deaths + @kill_margin ->
        case sources |> Enum.filter(&(&1.kills > 0)) |> Enum.sort_by(&(-&1.kills)) do
          [single] -> "#{name(single)} hat #{total} Kills"
          killers -> "#{names(killers)} haben zusammen #{total} Kills"
        end

      fed != [] ->
        top = Enum.max_by(fed, & &1.kills)
        "#{name(top)} hat #{top.kills} Kills"

      true ->
        nil
    end
  end

  defp level_fact([], _me), do: nil

  defp level_fact(sources, me) do
    top = Enum.max_by(sources, & &1.level)
    lead = top.level - me.level
    if me.level > 0 and lead >= @level_lead, do: "#{name(top)} ist #{lead} Level vor dir"
  end

  defp item_fact([], _me, _items), do: nil

  defp item_fact(sources, me, items) do
    own = EnemyTeamCore.item_gold(me.items, items)

    {top, value} =
      sources |> Enum.map(&{&1, EnemyTeamCore.item_gold(&1.items, items)}) |> max_by()

    lead = value - own

    if lead >= @item_lead,
      do: "#{name(top)} hat #{format_int(lead)} Gold mehr in Items als du"
  end

  defp max_by(pairs), do: Enum.max_by(pairs, &elem(&1, 1))

  defp deaths_fact(need, %Player{deaths: deaths}) when need in @answer_needs do
    if deaths >= @acute_deaths, do: "du bist #{deaths}× gestorben"
  end

  defp deaths_fact(_need, _me), do: nil

  # ---------------------------------------------------------------------------
  # 2. Stufen-Deckel
  # ---------------------------------------------------------------------------

  @doc "Kern-Items: eigene fertige Items ohne Stiefel."
  @spec core_items([pos_integer()], map()) :: non_neg_integer()
  def core_items(owned_finished, items), do: Enum.count(owned_finished, &(not boots?(items, &1)))

  defp cap(%Recommendation{tier: :strong, need: need} = rec, core_items, [])
       when need in @answer_needs and core_items < @strong_from_core_items,
       do: %{rec | tier: :recommended}

  defp cap(rec, _core_items, _facts), do: rec

  # ---------------------------------------------------------------------------
  # 3. Entscheidung
  # ---------------------------------------------------------------------------

  defp choose(advice, facts, me, gold, items) do
    standard = advice.next_item
    others = Enum.reject(advice.situational, &(standard && &1.item_id == standard.key))
    acute = Enum.find(others, &(&1.tier != :optional and Map.get(facts, &1.item_id, []) != []))
    top = List.first(others)

    cond do
      is_nil(standard) and is_nil(top) ->
        nil

      is_nil(standard) ->
        situational_pick(:no_standard, top, advice, others, me, gold, items, [])

      acute ->
        situational_pick(:acute, acute, advice, others, me, gold, items, facts[acute.item_id])

      thin?(advice) and top.tier in [:strong, :recommended] ->
        situational_pick(:thin, top, advice, others, me, gold, items, [])

      true ->
        standard_pick(advice, others, me, gold, items)
    end
  end

  defp thin?(%Advice{next_tier: :tentative, next_item: %Row{games: games}}),
    do: games < @thin_games

  defp thin?(_advice), do: false

  defp standard_pick(advice, others, me, gold, items) do
    row = advice.next_item
    primary = %PlanStep{item_id: row.key, name: row.label, source: :standard}
    then = Enum.find(others, &(&1.tier != :optional)) || List.first(others)

    plan =
      plan(
        [primary, then && situational_step(then), follow_up_step(advice)] ++
          Enum.map(others, &situational_step/1),
        me,
        items
      )

    then_step = Enum.at(plan, 1)
    then_rec = then_step && Enum.find(others, &(&1.item_id == then_step.item_id))
    supported? = Enum.any?(advice.situational, &(&1.item_id == row.key))

    reason =
      "#{row.label} (#{origin_label(advice)}, #{pct(row.win_rate)} in #{row.games} " <>
        "#{games_word(row.games)})" <>
        if(supported?, do: " – passt auch zu diesem Gegnerteam", else: "") <>
        then_text(then_step, then_rec) <> "."

    %BuyNow{
      item_id: row.key,
      name: row.label,
      source: :standard,
      mode: :standard,
      tier: advice.next_tier,
      reason: reason,
      then: then_step,
      plan: plan
    }
    |> with_purchase(me, gold, items)
  end

  defp situational_pick(mode, rec, advice, others, me, gold, items, facts) do
    standard = advice.next_item
    primary = situational_step(rec)
    rest = others |> Enum.reject(&(&1.item_id == rec.item_id)) |> Enum.map(&situational_step/1)

    standard_step =
      standard && %PlanStep{item_id: standard.key, name: standard.label, source: :standard}

    plan = plan([primary, standard_step, follow_up_step(advice)] ++ rest, me, items)

    %BuyNow{
      item_id: rec.item_id,
      name: rec.name,
      source: :situational,
      mode: mode,
      tier: rec.tier,
      reason: situational_reason(mode, rec, standard, facts),
      situation: facts,
      instead_of: standard && %{item_id: standard.key, name: standard.label},
      then: Enum.at(plan, 1),
      plan: plan
    }
    |> with_purchase(me, gold, items)
  end

  defp situational_reason(:acute, rec, standard, facts) do
    start = if standard, do: "Statt #{standard.label} zuerst ", else: "Zuerst "
    start <> "#{rec.name} #{answer_phrase(rec)}: #{Enum.join(facts, ", ")}."
  end

  defp situational_reason(:thin, rec, standard, _facts) do
    "Zuerst #{rec.name} #{answer_phrase(rec)} – für #{standard.label} gibt es erst " <>
      "#{standard.games} #{games_word(standard.games)} mit diesem Anfang."
  end

  defp situational_reason(:no_standard, rec, _standard, _facts) do
    "#{rec.name} #{answer_phrase(rec)} – für diesen Anfang gibt es noch keinen Kaufpfad " <>
      "aus deinen Spielen."
  end

  defp origin_label(%Advice{basis: :meta}), do: "Meta-Standard"
  defp origin_label(%Advice{next_tier: :standard}), do: "dein Standard"
  defp origin_label(_advice), do: "dein häufigster Kauf, wenige Daten"

  defp then_text(nil, _rec), do: ""
  defp then_text(step, nil), do: " – danach #{step.name}"
  defp then_text(step, rec), do: " – danach #{step.name} #{answer_phrase(rec)}"

  @doc """
  Kurze Antwort-Formel einer situativen Empfehlung, z. B. „gegen viel harte Kontrolle von
  Warwick und Lux“ (höchstens #{@max_names} Gegner).
  """
  @spec answer_phrase(Recommendation.t()) :: String.t()
  def answer_phrase(%Recommendation{need: need, champions: champions}) do
    from =
      case Enum.take(champions, @max_names) do
        [] -> ""
        list -> " von " <> join(Enum.map(list, & &1.champion_name))
      end

    case need do
      :anti_heal -> "gegen die Heilung" <> from
      :burst -> "gegen den Burst" <> from
      :crowd_control -> "gegen viel harte Kontrolle" <> from
      :armor -> "gegen den körperlichen Schaden" <> from
      :magic_resist -> "gegen den magischen Schaden" <> from
      :armor_pen -> "gegen die Rüstung" <> from
      :magic_pen -> "gegen die Magieresistenz" <> from
      :anti_tank -> "gegen das viele Leben" <> from
      _other -> "gegen dieses Gegnerteam"
    end
  end

  defp situational_step(%Recommendation{} = rec),
    do: %PlanStep{item_id: rec.item_id, name: rec.name, source: :situational}

  defp follow_up_step(%Advice{follow_up: %Row{key: key, label: label}}),
    do: %PlanStep{item_id: key, name: label, source: :standard}

  defp follow_up_step(_advice), do: nil

  # ---------------------------------------------------------------------------
  # 4. Plan
  # ---------------------------------------------------------------------------

  defp plan([primary | candidates], me, items) do
    candidates
    |> Enum.reject(&is_nil/1)
    |> Enum.reduce([primary], fn step, acc ->
      if length(acc) < @plan_size and fits?(step, acc, me.items, items),
        do: acc ++ [step],
        else: acc
    end)
  end

  defp fits?(step, plan, inventory, items) do
    ids = Enum.map(plan, & &1.item_id)
    anti_heal = Core.anti_heal_items()

    cond do
      step.item_id in inventory or step.item_id in ids -> false
      step.item_id in anti_heal and Enum.any?(ids ++ inventory, &(&1 in anti_heal)) -> false
      boots?(items, step.item_id) and Enum.any?(ids, &boots?(items, &1)) -> false
      Enum.any?(ids, &related?(&1, step.item_id, items)) -> false
      true -> true
    end
  end

  # Ist eines der beiden Items (transitiv) Komponente des anderen?
  defp related?(a, b, items), do: component?(a, b, items) or component?(b, a, items)

  defp component?(part, whole, items) do
    from = items |> Map.get(whole, %{}) |> Map.get(:from, [])
    part in from or Enum.any?(from, &component?(part, &1, items))
  end

  defp boots?(items, id) do
    case Map.get(items, id) do
      %{tags: tags} when is_list(tags) -> "Boots" in tags
      _ -> false
    end
  end

  # ---------------------------------------------------------------------------
  # 5. Teilkauf
  # ---------------------------------------------------------------------------

  defp with_purchase(%BuyNow{} = decision, me, gold, items) do
    {cost, complete?, parts} = Core.purchase_plan(decision.item_id, me.items, gold, items)

    line =
      cond do
        is_nil(cost) ->
          nil

        complete? ->
          "Du hast #{format_int(gold)} Gold – kauf jetzt #{decision.name} komplett für " <>
            "#{format_int(cost)} Gold."

        parts != [] ->
          "Du hast #{format_int(gold)} Gold – kauf jetzt " <>
            Enum.map_join(parts, " + ", & &1.name) <>
            " für #{format_int(Enum.sum_by(parts, & &1.cost))} Gold."

        true ->
          "Noch #{format_int(cost - gold)} Gold bis #{decision.name}."
      end

    %{
      decision
      | gold: gold,
        cost: cost,
        complete_now?: complete?,
        parts: if(complete?, do: [], else: parts),
        purchase_line: line
    }
  end

  # ---------------------------------------------------------------------------

  defp name(%Player{} = p), do: p.champion_name || p.champion_id || "?"
  defp names(players), do: players |> Enum.map(&name/1) |> join()

  defp join([single]), do: single
  defp join(list), do: Enum.join(Enum.drop(list, -1), ", ") <> " und " <> List.last(list)

  defp games_word(1), do: "Spiel"
  defp games_word(_n), do: "Spielen"

  defp pct(value) when is_number(value), do: "#{round(value)} %"

  defp format_int(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1.")
    |> String.reverse()
  end
end
