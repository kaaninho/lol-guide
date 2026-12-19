defmodule ElixirLolCode.LiveCompanion.Core do
  @moduledoc """
  Functional Core des Live-Begleiters: Item-Vergleich mit dem Lane-Gegner und
  Matchup-Spickzettel. Nur reine Funktionen.

  Verwendet nur, was im Spiel ohnehin sichtbar ist (Items, Level, Scoreboard per Tab aus der
  Live Client Data API) plus gespeicherte bzw. Meta-Statistiken. Keine Timer jeder Art.

  ## Item-Vergleich (`item_comparison/3`)

  Lane-Gegner: der einzige Gegner mit derselben `position` laut Client
  (`ItemAdvice.Core.lane/1`), sonst der übergebene Fallback-Champion (Heuristik der Seite).
  Fertige Items wie `Builds.Core.finished_items/2` (`finished: true` im Katalog von
  `StaticData`), Item-Wert = Summe der Gesamtpreise aller Items im Inventar.

  - **Vorteil**, wenn der Item-Wert um mindestens #{1_000} Gold höher ist, oder wenn du
    mindestens ein fertiges Item mehr hast und der Wert um mindestens #{500} Gold höher ist;
    **Nachteil** spiegelbildlich, sonst **ausgeglichen**.
  - **Level**: jeder Unterschied zählt; erreicht genau einer Level 6, 11 oder 16, wird das
    genannt (das Level steht im Spiel am Champion).

  ## Spickzettel (`cheat_sheet/1`)

  (a) Phase aus Meta-Winrate und Ø Gold-Diff (zuerst @15, sonst @10), nur mit mindestens
  #{30} Meta-Spielen im Duell und #{20} Spielen mit Timeline bis zu der Minute, sonst
  `:thin` („zu wenige Daten“):

  | Gold-Diff | Winrate ≥ #{52} % | Winrate ≤ #{48} % | dazwischen |
  |---|---|---|---|
  | ≥ +#{250} | `:strong` | `:early` | `:early` |
  | ≤ −#{250} | `:late` | `:hard` | `:late` |
  | dazwischen | `:strong` | `:hard` | `:even` |

  (b) eigene Bilanz aus der Matchup-Karte (`Matchups.Card`): genau dieses Duell; ab #{3}
  Spielen gilt sie als aussagekräftig, Lane-Diffs nur, wenn sie sich auf dieses Duell beziehen.

  (c) Build: bester Item-Kern (3 Items) und Keystone nach Winrate gegen genau diesen Gegner
  (Zeilen mit mindestens #{15} Spielen), sonst gegen alle (mindestens #{30} Spiele), sonst
  keiner.
  """

  alias ElixirLolCode.ItemAdvice.Core, as: ItemAdviceCore
  alias ElixirLolCode.LiveClient.{Player, Snapshot}
  alias ElixirLolCode.LiveCompanion.{CheatSheet, ItemComparison, Side}
  alias ElixirLolCode.Matchups.Card
  alias ElixirLolCode.Meta.{BuildRow, BuildsView, MatchupView}

  # Item-Vergleich
  @value_lead 1_000
  @value_lead_with_item 500
  @level_breakpoints [6, 11, 16]

  # Phase
  @phase_min_games 30
  @phase_min_timeline_games 20
  @gold_lead 250
  @winning_rate 52.0
  @losing_rate 48.0

  # Eigene Bilanz
  @own_min_games 3

  # Builds
  @min_vs_opponent_games 15
  @min_general_games 30
  @core_size 3

  @doc "Schwellen (für Doku und Tests)."
  @spec thresholds() :: map()
  def thresholds do
    %{
      value_lead: @value_lead,
      value_lead_with_item: @value_lead_with_item,
      level_breakpoints: @level_breakpoints,
      phase_min_games: @phase_min_games,
      phase_min_timeline_games: @phase_min_timeline_games,
      gold_lead: @gold_lead,
      winning_rate: @winning_rate,
      losing_rate: @losing_rate,
      own_min_games: @own_min_games,
      min_vs_opponent_games: @min_vs_opponent_games,
      min_general_games: @min_general_games
    }
  end

  # ---------------------------------------------------------------------------
  # Lane-Gegner
  # ---------------------------------------------------------------------------

  @doc """
  Lane-Gegner im Snapshot: `{player, :position}` (gleiche Rolle laut Client), sonst der Gegner
  mit dem Champion `fallback` (`{player, :fallback}`), sonst `nil`.
  """
  @spec lane_opponent(Snapshot.t(), String.t() | nil) ::
          {Player.t(), :position | :fallback} | nil
  def lane_opponent(%Snapshot{me: %Player{}, enemies: enemies} = snapshot, fallback) do
    case ItemAdviceCore.lane(snapshot) do
      {_role, id} when is_binary(id) ->
        enemies |> Enum.find(&(&1.champion_id == id)) |> tag(:position)

      _no_lane ->
        fallback_opponent(enemies, fallback)
    end
  end

  def lane_opponent(_snapshot, _fallback), do: nil

  defp fallback_opponent(enemies, fallback) when is_binary(fallback) and fallback != "" do
    key = String.downcase(fallback)

    enemies
    |> Enum.find(&(is_binary(&1.champion_id) and String.downcase(&1.champion_id) == key))
    |> tag(:fallback)
  end

  defp fallback_opponent(_enemies, _fallback), do: nil

  defp tag(nil, _basis), do: nil
  defp tag(player, basis), do: {player, basis}

  @doc "Rolle laut Client (`\"MIDDLE\"` …) oder `nil`."
  @spec role(Snapshot.t()) :: String.t() | nil
  def role(snapshot), do: snapshot |> ItemAdviceCore.lane() |> elem(0)

  # ---------------------------------------------------------------------------
  # Item-Vergleich
  # ---------------------------------------------------------------------------

  @doc """
  Item-Vergleich des Spielers am PC mit seinem Lane-Gegner (siehe Moduldoku). `items` =
  Item-Katalog aus `StaticData`. `nil` ohne `me` oder ohne bestimmbaren Lane-Gegner.
  """
  @spec item_comparison(Snapshot.t(), map(), String.t() | nil) :: ItemComparison.t() | nil
  def item_comparison(snapshot, items, fallback_opponent \\ nil)

  def item_comparison(%Snapshot{me: %Player{} = me} = snapshot, items, fallback) do
    case lane_opponent(snapshot, fallback) do
      nil -> nil
      {opponent, basis} -> compare(side(me, items), side(opponent, items), basis)
    end
  end

  def item_comparison(_snapshot, _items, _fallback), do: nil

  @doc "Eine Seite des Vergleichs aus einem Live-Client-Spieler."
  @spec side(Player.t(), map()) :: Side.t()
  def side(%Player{} = player, items) do
    finished = player.items |> Enum.filter(&finished?(items, &1)) |> Enum.uniq()

    %Side{
      champion_id: player.champion_id,
      champion_name: player.champion_name || player.champion_id,
      level: player.level,
      finished_items: finished,
      finished_count: length(finished),
      item_value: player.items |> Enum.map(&item_gold(items, &1)) |> Enum.sum()
    }
  end

  defp compare(%Side{} = me, %Side{} = opponent, basis) do
    value_diff = me.item_value - opponent.item_value
    finished_diff = me.finished_count - opponent.finished_count
    level_diff = me.level - opponent.level
    verdict = item_verdict(value_diff, finished_diff)
    breakpoint = breakpoint(me.level, opponent.level)

    %ItemComparison{
      me: me,
      opponent: opponent,
      opponent_basis: basis,
      value_diff: value_diff,
      finished_diff: finished_diff,
      level_diff: level_diff,
      verdict: verdict,
      level_verdict: sign_verdict(level_diff),
      breakpoint: breakpoint,
      summary: summary(me, opponent),
      advice: advice(verdict, level_diff),
      level_text: level_text(me.level, opponent.level, breakpoint)
    }
  end

  @doc "Item-Einschätzung aus Wert- und Item-Differenz (du minus Gegner)."
  @spec item_verdict(integer(), integer()) :: ItemComparison.verdict()
  def item_verdict(value_diff, finished_diff) do
    cond do
      value_diff >= @value_lead -> :ahead
      finished_diff >= 1 and value_diff >= @value_lead_with_item -> :ahead
      value_diff <= -@value_lead -> :behind
      finished_diff <= -1 and value_diff <= -@value_lead_with_item -> :behind
      true -> :even
    end
  end

  @doc "Level 6/11/16, das genau einer der beiden erreicht hat (sonst `nil`)."
  @spec breakpoint(non_neg_integer(), non_neg_integer()) :: 6 | 11 | 16 | nil
  def breakpoint(mine, theirs) do
    {low, high} = Enum.min_max([mine, theirs])
    @level_breakpoints |> Enum.filter(&(low < &1 and high >= &1)) |> List.last()
  end

  defp sign_verdict(diff) when diff > 0, do: :ahead
  defp sign_verdict(diff) when diff < 0, do: :behind
  defp sign_verdict(_diff), do: :even

  defp summary(me, opponent) do
    "Du: #{items_label(me.finished_count)} (#{gold(me.item_value)} g) · " <>
      "Gegner: #{opponent.finished_count} (#{gold(opponent.item_value)} g)"
  end

  defp items_label(1), do: "1 fertiges Item"
  defp items_label(n), do: "#{n} fertige Items"

  defp advice(:ahead, level_diff) when level_diff >= 0,
    do: "Item-Vorteil – guter Moment für Trades"

  defp advice(:ahead, _level_diff),
    do: "Item-Vorteil, aber Level-Nachteil – Trades nur mit Bedacht"

  defp advice(:behind, level_diff) when level_diff <= 0,
    do: "Item-Nachteil – lange Trades meiden, auf Farm und Hilfe spielen"

  defp advice(:behind, _level_diff),
    do: "Item-Nachteil, aber Level-Vorteil – kurze Trades sind möglich"

  defp advice(:even, level_diff) when level_diff > 0,
    do: "Items ausgeglichen, Level-Vorteil – kurze Trades lohnen sich"

  defp advice(:even, level_diff) when level_diff < 0,
    do: "Items ausgeglichen, Level-Nachteil – eher abwarten"

  defp advice(:even, _level_diff), do: "Items ausgeglichen – Trades entscheiden Skill und Wellen"

  defp level_text(mine, theirs, nil) when mine == theirs, do: "Gleiches Level (#{mine})"

  defp level_text(mine, theirs, nil) when mine > theirs,
    do: "Level-Vorteil (#{mine} vs. #{theirs})"

  defp level_text(mine, theirs, nil), do: "Level-Nachteil (#{mine} vs. #{theirs})"

  defp level_text(mine, theirs, bp) when mine > theirs,
    do: "Level-Vorteil (#{mine} vs. #{theirs}) – du hast Level #{bp} erreicht, er noch nicht"

  defp level_text(mine, theirs, bp),
    do: "Level-Nachteil (#{mine} vs. #{theirs}) – er hat Level #{bp} erreicht, du noch nicht"

  defp finished?(items, id), do: match?(%{finished: true}, Map.get(items, id))

  defp item_gold(items, id) do
    case Map.get(items, id) do
      %{gold: gold} when is_integer(gold) and gold > 0 -> gold
      _ -> 0
    end
  end

  # ---------------------------------------------------------------------------
  # Spickzettel
  # ---------------------------------------------------------------------------

  @typedoc """
  Eingabe für `cheat_sheet/1`: `champion`, `opponent` (Data-Dragon-IDs), optional
  `champion_name`, `opponent_name`, `role`, `meta_matchup` (`Meta.MatchupView` | nil),
  `card` (`Matchups.Card` | nil), `meta_builds` (`Meta.BuildsView` | nil), `items`, `runes`
  (Kataloge aus `StaticData`).
  """
  @type input :: %{
          required(:champion) => String.t(),
          required(:opponent) => String.t(),
          optional(atom()) => term()
        }

  @doc "Spickzettel für das Duell (siehe Moduldoku)."
  @spec cheat_sheet(input()) :: CheatSheet.t()
  def cheat_sheet(%{champion: champion, opponent: opponent} = input) do
    meta = meta_summary(Map.get(input, :meta_matchup))
    {phase, phase_text} = phase(Map.get(input, :meta_matchup))
    own = own_record(Map.get(input, :card))

    build =
      best_build(Map.get(input, :meta_builds), Map.get(input, :items, %{}), input[:runes] || %{})

    opponent_name = Map.get(input, :opponent_name) || opponent

    %CheatSheet{
      champion: champion,
      opponent: opponent,
      champion_name: Map.get(input, :champion_name) || champion,
      opponent_name: opponent_name,
      role: Map.get(input, :role),
      meta: meta,
      phase: phase,
      phase_text: phase_text,
      own: own,
      build: build,
      short: short(meta, phase_text, own, build, opponent_name)
    }
  end

  defp meta_summary(%MatchupView{} = view) do
    %{
      games: view.games,
      win_rate: view.win_rate,
      gold_10: view.gold.at_10,
      gold_15: view.gold.at_15,
      timeline_games: view.timeline_games,
      source: view.source
    }
  end

  defp meta_summary(_view), do: nil

  @doc """
  Phase des Duells aus den Meta-Werten: `{phase, Satz}` (Regeln in der Moduldoku).
  """
  @spec phase(MatchupView.t() | nil) :: {CheatSheet.phase(), String.t()}
  def phase(%MatchupView{games: games, win_rate: rate} = view)
      when games >= @phase_min_games and is_number(rate) do
    case early_gold(view) do
      nil ->
        {:thin, "Zu wenige Meta-Spiele mit Timeline für eine Einschätzung der Lane-Phase."}

      {minute, gold} ->
        phase = phase_for(gold, rate)
        {phase, phase_text(phase, minute, gold, rate)}
    end
  end

  def phase(_view),
    do:
      {:thin,
       "Zu wenige Meta-Daten zu diesem Duell (mindestens #{@phase_min_games} Spiele nötig)."}

  defp early_gold(%MatchupView{gold: gold, timeline_games: tl}) do
    cond do
      is_number(gold.at_15) and Map.get(tl, :at_15, 0) >= @phase_min_timeline_games ->
        {15, gold.at_15}

      is_number(gold.at_10) and Map.get(tl, :at_10, 0) >= @phase_min_timeline_games ->
        {10, gold.at_10}

      true ->
        nil
    end
  end

  defp phase_for(gold, rate) do
    lead = gold >= @gold_lead
    behind = gold <= -@gold_lead
    wins = rate >= @winning_rate
    loses = rate <= @losing_rate

    cond do
      lead and wins -> :strong
      lead -> :early
      behind and loses -> :hard
      behind -> :late
      wins -> :strong
      loses -> :hard
      true -> :even
    end
  end

  defp phase_text(phase, minute, gold, rate) do
    facts = "Ø Gold @#{minute} #{signed(round(gold))}, Winrate #{percent(rate)}"

    case phase do
      :early ->
        "Führt früh (#{facts}), verliert aber insgesamt – früh Druck machen, späte Phase meiden."

      :late ->
        "Früh schwächer (#{facts}), gewinnt aber insgesamt – Lane sicher spielen, du skalierst."

      :strong ->
        "Gutes Duell (#{facts}) – Vorteile früh nutzen und ausbauen."

      :hard ->
        "Schweres Duell (#{facts}) – sicher farmen, auf Jungler und Teamfights spielen."

      :even ->
        "Ausgeglichenes Duell (#{facts}) – Wellen und Trades entscheiden."
    end
  end

  @doc "Eigene Bilanz aus der Matchup-Karte (genau dieses Duell) oder `nil` ohne Karte."
  @spec own_record(Card.t() | nil) :: map() | nil
  def own_record(%Card{record: record} = card) do
    lane? = card.scope == :matchup

    %{
      games: record.games,
      wins: record.wins,
      losses: record.losses,
      win_rate: if(record.games > 0, do: record.win_rate),
      gold_10: if(lane?, do: card.lane.gold.at_10),
      gold_15: if(lane?, do: card.lane.gold.at_15),
      cs_15: if(lane?, do: card.lane.cs.at_15),
      lane_games: if(lane?, do: card.lane.games, else: 0),
      enough?: record.games >= @own_min_games
    }
  end

  def own_record(_card), do: nil

  @doc """
  Bester Kern (#{@core_size} Items) und Keystone aus den Meta-Builds: gegen den Gegner, wenn
  genug Spiele, sonst gegen alle (siehe Moduldoku).
  """
  @spec best_build(BuildsView.t() | nil, map(), map()) :: map()
  def best_build(view, items \\ %{}, runes \\ %{})

  def best_build(%BuildsView{} = view, items, runes) do
    {core, core_origin} = pick(view, :core, &(is_list(&1.key) and length(&1.key) == @core_size))
    {keystone, keystone_origin} = pick(view, :keystone, &is_integer(&1.key))

    %{
      core: core && Map.put(row(core), :names, Enum.map(core.key, &item_name(items, &1))),
      core_origin: core_origin,
      keystone: keystone && Map.put(row(keystone), :name, rune_name(runes, keystone.key)),
      keystone_origin: keystone_origin,
      source: view.source,
      opponent_source: view.opponent_source
    }
  end

  def best_build(_view, _items, _runes),
    do: %{core: nil, core_origin: nil, keystone: nil, keystone_origin: nil}

  defp pick(view, kind, valid?) do
    vs = best_row(Map.get(view.vs_opponent || %{}, kind, []), valid?, @min_vs_opponent_games)

    if vs do
      {vs, :vs_opponent}
    else
      case best_row(Map.get(view.rows || %{}, kind, []), valid?, @min_general_games) do
        nil -> {nil, nil}
        row -> {row, :general}
      end
    end
  end

  defp best_row(rows, valid?, min_games) do
    rows
    |> Enum.filter(fn %BuildRow{} = row ->
      valid?.(row) and row.games >= min_games and is_number(row.win_rate)
    end)
    |> Enum.max_by(&{&1.win_rate, &1.games}, fn -> nil end)
  end

  defp row(%BuildRow{} = row), do: %{key: row.key, games: row.games, win_rate: row.win_rate}

  defp item_name(items, id) do
    case Map.get(items, id) do
      %{name: name} -> name
      _ -> "Item #{id}"
    end
  end

  defp rune_name(runes, id) do
    case Map.get(runes, id) do
      %{name: name} -> name
      _ -> "Rune #{id}"
    end
  end

  defp short(meta, phase_text, own, build, opponent_name) do
    [
      meta_line(meta, phase_text),
      own_line(own, opponent_name),
      build_line(build)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp meta_line(%{games: games, win_rate: rate}, phase_text)
       when games >= @phase_min_games and is_number(rate),
       do: "Meta #{percent(rate)} (#{gold(games)} Spiele): " <> short_phase(phase_text)

  defp meta_line(_meta, _phase_text), do: "Meta: zu wenige Daten zu diesem Duell"

  defp short_phase(text), do: text |> String.split(" – ") |> List.last()

  defp own_line(%{enough?: true} = own, opponent_name),
    do:
      "Du vs. #{opponent_name}: #{own.wins}S #{own.losses}N (#{percent(own.win_rate)})" <>
        if(is_number(own.gold_15), do: ", Ø Gold @15 #{signed(round(own.gold_15))}", else: "")

  defp own_line(%{games: games}, opponent_name) when games > 0,
    do: "Du vs. #{opponent_name}: erst #{games} Spiel(e) – zu wenige Daten"

  defp own_line(_own, opponent_name), do: "Du vs. #{opponent_name}: noch keine eigenen Spiele"

  defp build_line(%{core: nil, keystone: nil}), do: nil

  defp build_line(build) do
    [
      build.keystone && build.keystone.name,
      build.core && Enum.join(build.core.names, " → ")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
    |> then(&"Build: #{&1}#{origin_suffix(build)}")
  end

  defp origin_suffix(build) do
    if :vs_opponent in [build.core_origin, build.keystone_origin],
      do: " (gegen ihn)",
      else: " (allgemein)"
  end

  @doc """
  Fehlendes Gold bis zum empfohlenen Item: `target_cost` (Preis abzüglich eigener Komponenten,
  siehe `ItemAdvice.Advice`) minus aktuelles Gold, mindestens 0; `nil` ohne Ziel.
  """
  @spec missing_gold(non_neg_integer() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def missing_gold(nil, _gold), do: nil
  def missing_gold(target_cost, gold), do: max(target_cost - gold, 0)

  # ---------------------------------------------------------------------------
  # Formatierung
  # ---------------------------------------------------------------------------

  @doc "Ganzzahl mit Tausenderpunkt (\"6.100\")."
  @spec gold(integer()) :: String.t()
  def gold(n) when is_integer(n) and n < 0, do: "-" <> gold(-n)

  def gold(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1.")
    |> String.reverse()
  end

  defp signed(n) when n > 0, do: "+#{gold(n)}"
  defp signed(n), do: gold(n)

  defp percent(nil), do: "–"

  defp percent(rate),
    do:
      "#{rate |> Kernel.*(1.0) |> Float.round(1) |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")} %"
end
