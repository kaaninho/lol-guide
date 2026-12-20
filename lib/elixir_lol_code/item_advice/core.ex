defmodule ElixirLolCode.ItemAdvice.Core do
  @moduledoc """
  Functional Core für „Was kaufe ich als Nächstes?“ während eines Spiels. Nur reine
  Funktionen; alle Daten (Snapshot, eigene Builds, Item- und Champion-Kataloge) kommen
  als Argument.

  ## 1. Nächstes fertiges Item

  Aus jedem eigenen Spiel mit diesem Champion wird der Kernpfad gebildet: die fertigen
  Items in Kaufreihenfolge (`Builds.Core.finished_items/2`, gleiche Definition wie die
  Builds-Seite). Der Live-Client kennt nur Slots, nicht die Kaufreihenfolge – deshalb
  passt ein Pfad, wenn seine ersten `k` Items als MENGE den `k` eigenen fertigen Items
  entsprechen. Der nächste Schritt eines Pfads ist sein Item `k + 1`.

  Kandidaten werden wie auf der Builds-Seite bewertet (`Insights.Row`, vorsichtige
  Winrate = untere Wilson-Grenze). Reihenfolge der Fallbacks (`Advice.basis`):
  `:win_rate` (Kandidaten mit ≥ `min_games` Spielen, beste vorsichtige Winrate) →
  `:frequency` (passende Pfade, aber zu wenig Spiele: häufigster nächster Schritt) →
  `:relaxed` (Pfade, die alle eigenen Items in beliebiger Position enthalten: erstes
  fehlendes Item) → `:popular` (häufigstes noch fehlende fertige Item) → `:none`.

  **Meta-Kernpfade** (`meta_builds` = `Meta.BuildsView`, Silber/Gold): Sind die eigenen
  Daten dünn – Basis nicht `:win_rate` oder weniger als #{10} eigene Spiele mit dem
  Champion –, werden stattdessen die Meta-Kerne (`:core`, erste 3 fertige Items) genauso
  per Präfix ausgewertet (`basis: :meta`). Gegen den Lane-Gegner (gleiche `position` im
  Live-Client) gelten dessen Kerne, wenn es dort genug Spiele gibt, sonst die Kerne gegen
  alle. Gibt es auch dort keinen passenden Pfad, bleibt die eigene Empfehlung.

  ## 2. Situative Hinweise (höchstens #{2})

  - **Anti-Heilung**, wenn ein Gegner einen Champion mit starker Heilung im Kit spielt
    (Konstante `healing_champions/0`) oder mindestens zwei Gegner ein Item mit
    Lebensraub/Omnivampir besitzen (Data-Dragon-Tags `LifeSteal`/`SpellVamp`). Entfällt,
    wenn man schon ein Anti-Heil-Item hat.
  - **Rüstung** bzw. **Magieresistenz**, wenn mindestens 70 % der einschätzbaren Gegner
    (mindestens drei) überwiegend körperlichen bzw. magischen Schaden machen. Grundlage
    ist das echte Schadensprofil des Champions aus den Meta-Daten bzw. gespeicherten Spielen
    (`damage_profiles`, siehe `EnemyTeam.Core`: ≥ 60 % eines Typs, sonst gemischt), sobald
    es genug Spiele gibt – sonst Riots grobe Einstufung `info.attack`/`info.magic` aus
    `champion.json` (höher gewinnt, Gleichstand zählt halb). Gemischt zählt halb.

  Das vorgeschlagene Item hängt von der eigenen Klasse ab: `:tank` (erster Tag „Tank“),
  `:ap` (`magic` > `attack`), sonst `:ad`; es wird nur genannt, wenn es im Katalog
  der Version vorkommt.

  ## 3. Situativ empfohlen

  `Advice.situational` = `ItemAdvice.Situational.recommend/2`: bis zu drei Items, die
  gegen genau dieses Gegnerteam am meisten bringen (Heiler, Tanks, Burst, Kontrolle,
  Schadensart; gefütterte Gegner zählen mehr), jeweils mit Begründung. Items aus den
  eigenen Kernpfaden des Champions bekommen einen kleinen Bonus.

  ## 4. Begründung des Kaufpfad-Items (`Advice.next_reasons`)

  Deutsche Sätze aus genau den Zahlen, die die Auswahl getroffen haben (wichtigster zuerst):

  1. Herkunft je Basis, z. B. `:win_rate` „In 10 von 14 deiner Ahri-Spiele mit diesem
     Anfang als 3. Item gekauft – Winrate 70 % (vorsichtig 40 %).“, `:frequency` „Dein
     häufigstes 3. Item mit Ahri nach diesem Anfang (2 von 3 Spielen, Winrate 50 %) – …“,
     `:relaxed`/`:popular` mit den eigenen Items, `:meta` „Häufigstes 3. Item im Meta
     (Silber/Gold, gegen Zed): 75 % der 400 Spiele mit diesem Anfang, Winrate 53 %. Du hast
     erst 1 eigenes Spiel mit Ahri.“
  2. Kaufpfad (ab einem eigenen fertigen Item, nur bei Präfix-Treffern): „Nächster Schritt
     deines Kaufpfads: Ludens Echo → Schattenflamme → Rabadons Todeshaube.“ – Reihenfolge
     der eigenen Items = häufigste Reihenfolge der passenden Pfade mit diesem nächsten Item.
  3. Eigene Komponenten: „Du hast schon Unnötig großer Stab – noch 2.400 Gold.“
  4. Situative Stütze, wenn `Advice.situational` dasselbe Item enthält:
     „Passt auch zum Gegnerteam: <Begründung der situativen Empfehlung>“.

  `Advice.next_tier`: `:standard` („Standard-Kauf“) bei `:win_rate` bzw. `:meta` ohne
  `low_sample`, sonst `:tentative`.

  ## 5. Jetzt kaufbar

  Der Rezeptbaum (`from`) des empfohlenen Items wird gegen das eigene Inventar
  aufgelöst (vorhandene Komponenten werden verbraucht und angerechnet; Preis eines
  Knotens = Kombinationspreis + fehlende Komponenten). Reicht das Gold für das ganze
  Item, wird es komplett empfohlen, sonst gierig die teuersten fehlenden Komponenten,
  die noch ins Gold passen (bei zu teuren Komponenten deren Unterkomponenten).

  ## 6. Eine Entscheidung „Kauf jetzt“

  `Advice.follow_up` = Standard-Item nach `next_item` (gleiche Auswertung mit `next_item`
  als zusätzlichem eigenen Item). Zum Schluss entscheidet `ItemAdvice.Decision.decide/3`
  zwischen Kaufpfad und situativen Empfehlungen (`Advice.decision`, Plan der nächsten
  Käufe, Teilkauf) und deckelt die Stufen der situativen Empfehlungen vor dem 2. Kern-Item.
  """

  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.EnemyTeam.Core, as: EnemyTeamCore
  alias ElixirLolCode.EnemyTeam.DamageProfile
  alias ElixirLolCode.Insights.Core, as: InsightsCore
  alias ElixirLolCode.Insights.Row
  alias ElixirLolCode.ItemAdvice.{Advice, Decision, Hint, Purchase, Situational}
  alias ElixirLolCode.LiveClient.{Player, Snapshot}
  alias ElixirLolCode.Meta.{BuildRow, BuildsView}

  @default_min_games 3
  @max_alternatives 2
  @max_hints 2
  @damage_share 0.7
  @min_known_enemies 3
  @thin_games 10
  @meta_min_games 10

  # Champions mit starker Heilung im Kit (Data-Dragon-IDs).
  @healing_champions ~w(Aatrox Briar DrMundo Fiddlesticks Illaoi Maokai Milio Nami Olaf Renata
                        Seraphine Sona Soraka Swain Sylas Trundle Vladimir Volibear Warwick Yuumi Zac)

  @heal_tags ["LifeSteal", "SpellVamp"]

  # Items mit Wundheilung (Komponenten und fertige Items).
  @anti_heal_items [3123, 3033, 6609, 3916, 3165, 3011, 3076, 3075]

  # Vorschlag je Hinweis und eigener Klasse.
  @hint_items %{
    anti_heal: %{ad: 3123, ap: 3916, tank: 3076},
    armor: %{ad: 6333, ap: 3157, tank: 3143},
    magic_resist: %{ad: 3156, ap: 3102, tank: 3065}
  }

  @type input :: %{
          required(:snapshot) => Snapshot.t(),
          required(:builds) => [PlayerBuild.t()],
          required(:items) => map(),
          required(:champions) => map(),
          optional(:damage_profiles) => EnemyTeamCore.profiles(),
          optional(:meta_builds) => BuildsView.t() | nil,
          optional(:version) => String.t()
        }

  @doc "Items mit Wundheilung (Komponenten und fertige Items)."
  @spec anti_heal_items() :: [pos_integer()]
  def anti_heal_items, do: @anti_heal_items

  @doc "Champions mit starker Heilung im Kit (Data-Dragon-IDs)."
  @spec healing_champions() :: [String.t()]
  def healing_champions, do: @healing_champions

  @doc """
  Empfehlung für den Spieler am PC (`snapshot.me`). Optionen: `min_games` (Default
  #{@default_min_games}). Ohne `me` → `{:error, :no_player}`.
  """
  @spec advise(input(), keyword()) :: {:ok, Advice.t()} | {:error, :no_player}
  def advise(input, opts \\ [])

  def advise(%{snapshot: %Snapshot{me: %Player{} = me} = snapshot} = input, opts) do
    items = input.items
    min_games = Keyword.get(opts, :min_games, @default_min_games)
    owned_finished = me.items |> Enum.filter(&finished?(items, &1)) |> Enum.uniq()

    paths =
      for %PlayerBuild{champion_name: champion} = build <- input.builds,
          champion == me.champion_id,
          path = BuildsCore.finished_items(build, items),
          path != [],
          do: {path, build.win == true}

    {basis, rows} = next_item_rows(paths, owned_finished, items, min_games)

    {basis, rows, meta} =
      with_meta(
        {basis, rows},
        length(paths),
        Map.get(input, :meta_builds),
        owned_finished,
        items
      )

    next_item = List.first(rows)
    gold = snapshot.current_gold
    damage_profiles = Map.get(input, :damage_profiles, %{})

    {target_cost, complete_now?, buy_now} =
      purchase_plan(next_item && next_item.key, me.items, gold, items)

    situational =
      Situational.recommend(%{
        snapshot: snapshot,
        items: items,
        champions: input.champions,
        damage_profiles: damage_profiles,
        meta_builds: Map.get(input, :meta_builds),
        own_items: paths |> Enum.flat_map(&elem(&1, 0)) |> Enum.uniq()
      })

    reasons =
      next_reasons(%{
        basis: basis,
        row: next_item,
        rows: rows,
        owned: owned_finished,
        champion: me.champion_name || me.champion_id,
        champion_games: length(paths),
        paths: if(basis == :meta, do: meta.paths, else: Enum.map(paths, &elem(&1, 0))),
        meta: meta,
        components: owned_components(next_item && next_item.key, me.items, items),
        target_cost: target_cost,
        situational: situational,
        items: items
      })

    follow_up = follow_up(basis, next_item, paths, meta, owned_finished, items, min_games)

    advice = %Advice{
      champion_id: me.champion_id,
      champion_name: me.champion_name,
      owned_finished: owned_finished,
      next_item: next_item,
      alternatives: rows |> Enum.drop(1) |> Enum.take(@max_alternatives),
      basis: if(next_item, do: basis, else: :none),
      meta_source: if(next_item && basis == :meta, do: meta.source),
      next_reasons: reasons,
      next_tier: next_tier(basis, next_item),
      champion_games: length(paths),
      hints: hints(me, snapshot.enemies, items, input.champions, damage_profiles),
      situational: situational,
      gold: gold,
      target_cost: target_cost,
      complete_now?: complete_now?,
      buy_now: buy_now,
      follow_up: follow_up,
      version: Map.get(input, :version)
    }

    {:ok, Decision.decide(advice, snapshot, items)}
  end

  def advise(_input, _opts), do: {:error, :no_player}

  # ---------------------------------------------------------------------------
  # 1. Nächstes Item
  # ---------------------------------------------------------------------------

  @doc """
  Kandidaten für das nächste fertige Item, beste zuerst, und die Basis der Auswahl
  (siehe Moduldoku). `paths` = `[{fertige Items in Kaufreihenfolge, gewonnen?}]`.
  """
  @spec next_item_rows([{[pos_integer()], boolean()}], [pos_integer()], map(), pos_integer()) ::
          {Advice.basis(), [Row.t()]}
  def next_item_rows(paths, owned_finished, items, min_games \\ @default_min_games) do
    owned = MapSet.new(owned_finished)
    k = MapSet.size(owned)

    prefix_steps =
      for {path, win} <- paths,
          length(path) > k,
          MapSet.new(Enum.take(path, k)) == owned,
          do: {Enum.at(path, k), win}

    relaxed_steps =
      for {path, win} <- paths,
          MapSet.subset?(owned, MapSet.new(path)),
          next = Enum.find(path, &(not MapSet.member?(owned, &1))),
          do: {next, win}

    popular_steps =
      for {path, win} <- paths,
          item <- path,
          not MapSet.member?(owned, item),
          do: {item, win}

    prefix_rows = rows(prefix_steps, items, min_games)
    trusted = Enum.reject(prefix_rows, & &1.low_sample)

    cond do
      trusted != [] ->
        {:win_rate, trusted ++ by_frequency(Enum.filter(prefix_rows, & &1.low_sample))}

      prefix_rows != [] ->
        {:frequency, by_frequency(prefix_rows)}

      relaxed_steps != [] ->
        {:relaxed, relaxed_steps |> rows(items, min_games) |> by_frequency()}

      popular_steps != [] ->
        {:popular, popular_steps |> rows(items, min_games) |> by_frequency()}

      true ->
        {:none, []}
    end
  end

  @doc """
  Lane-Rolle und Lane-Gegner laut Live-Client: `{position | nil, champion_id | nil}`.
  Gegner = der einzige Gegner mit derselben `position` (bei Gegnern oft leer → `nil`).
  """
  @spec lane(Snapshot.t()) :: {String.t() | nil, String.t() | nil}
  def lane(%Snapshot{me: %Player{position: position}, enemies: enemies})
      when is_binary(position) and position != "" do
    case Enum.filter(enemies, &(&1.position == position)) do
      [%Player{champion_id: id}] -> {position, id}
      _ -> {position, nil}
    end
  end

  def lane(_snapshot), do: {nil, nil}

  # Standard-Item nach `next_item`: dieselbe Auswertung mit `next_item` als eigenem Item.
  defp follow_up(_basis, nil, _paths, _meta, _owned, _items, _min_games), do: nil

  defp follow_up(:meta, %Row{key: key}, _paths, %{cores: cores}, owned, items, _min_games),
    do: cores |> meta_rows(owned ++ [key], items) |> List.first()

  defp follow_up(_basis, %Row{key: key}, paths, _meta, owned, items, min_games) do
    {_basis, rows} = next_item_rows(paths, owned ++ [key], items, min_games)
    List.first(rows)
  end

  # Meta-Kerne statt dünner eigener Daten (siehe Moduldoku).
  defp with_meta({basis, rows}, champion_games, %BuildsView{} = view, owned, items)
       when basis != :win_rate or champion_games < @thin_games do
    {cores, source, opponent} = meta_cores(view)

    case meta_rows(cores, owned, items) do
      [] ->
        {basis, rows, nil}

      meta_rows ->
        {:meta, meta_rows,
         %{source: source, opponent: opponent, cores: cores, paths: Enum.map(cores, & &1.key)}}
    end
  end

  defp with_meta({basis, rows}, _games, _view, _owned, _items), do: {basis, rows, nil}

  defp meta_cores(%BuildsView{opponent_source: %{low_sample?: false} = source} = view)
       when is_map_key(view.vs_opponent, :core),
       do: {view.vs_opponent.core, source, view.opponent}

  defp meta_cores(view), do: {Map.get(view.rows, :core, []), view.source, nil}

  defp meta_rows(cores, owned_finished, items) do
    owned = MapSet.new(owned_finished)
    k = MapSet.size(owned)

    rows =
      for %BuildRow{key: path, games: games, wins: wins} <- cores,
          length(path) > k,
          MapSet.new(Enum.take(path, k)) == owned do
        {Enum.at(path, k), games, wins}
      end
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.map(fn {item, steps} ->
        games = Enum.sum_by(steps, &elem(&1, 1))
        wins = Enum.sum_by(steps, &elem(&1, 2))
        row(item, games, wins, items, @meta_min_games)
      end)
      |> Enum.sort_by(&{-&1.confidence, -&1.games, &1.key})

    trusted = Enum.reject(rows, & &1.low_sample)
    if trusted != [], do: trusted ++ Enum.filter(rows, & &1.low_sample), else: by_frequency(rows)
  end

  defp row(item, games, wins, items, min_games) do
    %Row{
      key: item,
      label: item_name(items, item),
      games: games,
      wins: wins,
      losses: games - wins,
      win_rate: percent(wins, games),
      confidence: Float.round(InsightsCore.wilson_lower_bound(wins, games) * 100, 1),
      low_sample: games < min_games,
      metrics: %{}
    }
  end

  defp rows(steps, items, min_games) do
    steps
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {item, results} ->
      row(item, length(results), Enum.count(results, & &1), items, min_games)
    end)
    |> Enum.sort_by(&{-&1.confidence, -&1.games, &1.key})
  end

  defp by_frequency(rows), do: Enum.sort_by(rows, &{-&1.games, -&1.confidence, &1.key})

  # ---------------------------------------------------------------------------
  # Begründung (siehe Moduldoku, Abschnitt 4)
  # ---------------------------------------------------------------------------

  defp next_tier(basis, %Row{low_sample: false}) when basis in [:win_rate, :meta], do: :standard
  defp next_tier(_basis, %Row{}), do: :tentative
  defp next_tier(_basis, nil), do: nil

  defp next_reasons(%{row: nil}), do: []

  defp next_reasons(%{row: row} = ctx) do
    [
      origin_reason(ctx.basis, row, ctx),
      path_reason(ctx),
      component_reason(ctx.components, ctx.target_cost),
      situational_reason(ctx.situational, row.key)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp origin_reason(:win_rate, row, ctx) do
    total = Enum.sum_by(ctx.rows, & &1.games)
    trusted = Enum.count(ctx.rows, &(not &1.low_sample))

    best =
      if trusted > 1, do: " Beste vorsichtige Winrate von #{trusted} Möglichkeiten.", else: ""

    "#{share_phrase(row.games, total, ctx)} als #{length(ctx.owned) + 1}. Item gekauft – " <>
      "Winrate #{pct(row.win_rate)} (vorsichtig #{pct(row.confidence)})." <> best
  end

  defp origin_reason(:frequency, row, ctx) do
    total = Enum.sum_by(ctx.rows, & &1.games)

    start = if ctx.owned == [], do: "", else: " nach diesem Anfang"

    "Dein häufigstes #{length(ctx.owned) + 1}. Item mit #{ctx.champion}#{start} " <>
      "(#{row.games} von #{total} #{games_word(total, :dative)}, Winrate #{pct(row.win_rate)}) – " <>
      "für eine sichere Winrate noch zu wenige Spiele."
  end

  defp origin_reason(:relaxed, row, ctx) do
    "Kein eigenes #{champion_games(ctx.champion)}-Spiel mit genau diesem Anfang – " <>
      "in #{row.games} #{games_word(row.games, :dative)} mit #{item_names(ctx.owned, ctx.items)} " <>
      "kam es als nächstes fertiges Item (Winrate #{pct(row.win_rate)})."
  end

  defp origin_reason(:popular, row, ctx) do
    "Deine fertigen Items passen zu keinem eigenen Kaufpfad – dein häufigstes noch " <>
      "fehlendes Item mit #{ctx.champion} (in #{row.games} von #{ctx.champion_games} " <>
      "#{games_word(ctx.champion_games, :dative)}, Winrate #{pct(row.win_rate)})."
  end

  defp origin_reason(:meta, row, ctx) do
    total = Enum.sum_by(ctx.rows, & &1.games)
    most? = row.games >= Enum.max_by(ctx.rows, & &1.games).games
    kind = if most?, do: "Häufigstes", else: "Stärkstes"
    against = if ctx.meta.opponent, do: ", gegen #{ctx.meta.opponent}", else: ""
    start = if ctx.owned == [], do: "", else: " mit diesem Anfang"

    "#{kind} #{length(ctx.owned) + 1}. Item im Meta (#{tiers(ctx.meta.source)}#{against}): " <>
      "#{pct(percent(row.games, total))} der #{format_int(total)} Spiele#{start}, " <>
      "Winrate #{pct(row.win_rate)}." <> thin_own(ctx.champion_games, ctx.champion)
  end

  defp origin_reason(_basis, _row, _ctx), do: nil

  # „In 3 von 4 deiner Ahri-Spiele mit diesem Anfang“ / „In allen 3 …“ / „In deinem einzigen …“
  defp share_phrase(games, total, ctx) do
    start = start_phrase(ctx)
    champ = champion_games(ctx.champion)

    cond do
      total == 1 -> "In deinem bisher einzigen #{champ}-Spiel#{start}"
      games == total -> "In allen #{total} deiner #{champ}-Spiele#{start}"
      true -> "In #{games} von #{total} deiner #{champ}-Spiele#{start}"
    end
  end

  defp start_phrase(%{owned: []}), do: ""
  defp start_phrase(_ctx), do: " mit diesem Anfang"

  defp thin_own(0, champion), do: " Noch keine eigenen Spiele mit #{champion}."
  defp thin_own(1, champion), do: " Du hast erst 1 eigenes Spiel mit #{champion}."
  defp thin_own(n, champion), do: " Du hast erst #{n} eigene Spiele mit #{champion}."

  # Nur bei Präfix-Treffern (Kaufreihenfolge bekannt) und mindestens einem eigenen Item.
  defp path_reason(%{owned: []}), do: nil

  defp path_reason(%{basis: basis} = ctx) when basis in [:win_rate, :frequency, :meta] do
    owned = MapSet.new(ctx.owned)
    k = MapSet.size(owned)
    item = ctx.row.key

    orders =
      for path <- ctx.paths,
          length(path) > k,
          Enum.at(path, k) == item,
          prefix = Enum.take(path, k),
          MapSet.new(prefix) == owned,
          do: prefix

    case orders do
      [] ->
        nil

      orders ->
        {prefix, _count} =
          orders |> Enum.frequencies() |> Enum.max_by(fn {p, n} -> {n, Enum.map(p, &(-&1))} end)

        whose = if basis == :meta, do: "des Meta-Kaufpfads", else: "deines Kaufpfads"

        "Nächster Schritt #{whose}: #{Enum.map_join(prefix ++ [item], " → ", &item_name(ctx.items, &1))}."
    end
  end

  defp path_reason(_ctx), do: nil

  defp component_reason([], _cost), do: nil
  defp component_reason(_components, nil), do: nil

  defp component_reason(components, cost) do
    names = components |> Enum.map(& &1.name) |> join_names()
    "Du hast schon #{names} – noch #{format_int(cost)} Gold."
  end

  defp situational_reason(recommendations, item_id) do
    case Enum.find(recommendations, &(&1.item_id == item_id)) do
      %{reason: reason} when is_binary(reason) -> "Passt auch zum Gegnerteam: #{reason}"
      _ -> nil
    end
  end

  @doc """
  Eigene Komponenten aus `inventory`, die im Rezept von `target` aufgehen (gleiche
  Verrechnung wie `purchase_plan/4`), als `Purchase` mit dem Listenpreis der Komponente.
  """
  @spec owned_components(pos_integer() | nil, [pos_integer()], map()) :: [Purchase.t()]
  def owned_components(nil, _inventory, _items), do: []

  def owned_components(target, inventory, items) do
    from = items |> Map.get(target, %{}) |> Map.get(:from, [])
    {owned, _inventory} = collect_owned(from, inventory, items)

    Enum.map(owned, fn id ->
      %Purchase{
        item_id: id,
        name: item_name(items, id),
        cost: Map.get(items, id, %{})[:gold] || 0
      }
    end)
  end

  defp collect_owned(ids, inventory, items) do
    Enum.reduce(ids, {[], inventory}, fn id, {acc, inventory} ->
      if id in inventory do
        {acc ++ [id], List.delete(inventory, id)}
      else
        from = items |> Map.get(id, %{}) |> Map.get(:from, [])
        {more, inventory} = collect_owned(from, inventory, items)
        {acc ++ more, inventory}
      end
    end)
  end

  @tier_names %{
    "IRON" => "Eisen",
    "BRONZE" => "Bronze",
    "SILVER" => "Silber",
    "GOLD" => "Gold",
    "PLATINUM" => "Platin",
    "EMERALD" => "Smaragd",
    "DIAMOND" => "Diamant"
  }

  defp tiers(%{tiers: [_ | _] = tiers}),
    do: Enum.map_join(tiers, "/", &Map.get(@tier_names, &1, String.capitalize(&1)))

  defp tiers(_source), do: "Silber/Gold"

  defp champion_games(champion), do: String.replace(champion || "Champion", " ", "-")

  # Dativ: „in 1 Spiel“, „von 3 Spielen“.
  defp games_word(1, :dative), do: "Spiel"
  defp games_word(_n, :dative), do: "Spielen"

  defp item_names(ids, items), do: ids |> Enum.map(&item_name(items, &1)) |> join_names()

  defp join_names([single]), do: single

  defp join_names(list),
    do: Enum.join(Enum.drop(list, -1), ", ") <> " und " <> List.last(list)

  defp pct(value) when is_number(value), do: "#{round(value)} %"

  defp format_int(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1.")
    |> String.reverse()
  end

  # ---------------------------------------------------------------------------
  # 2. Situative Hinweise
  # ---------------------------------------------------------------------------

  @doc """
  Situative Hinweise für `me` gegen `enemies` (höchstens #{@max_hints}, Reihenfolge:
  Anti-Heilung, Rüstung, Magieresistenz). `champions` = `StaticData.champions/1`,
  `damage_profiles` = echte Profile (`EnemyTeam.damage_profiles/0`, optional).
  """
  @spec hints(Player.t(), [Player.t()], map(), map(), EnemyTeamCore.profiles()) :: [Hint.t()]
  def hints(%Player{} = me, enemies, items, champions, damage_profiles \\ %{}) do
    class = champion_class(Map.get(champions, me.champion_id))

    [
      anti_heal_hint(me, enemies, items, class),
      damage_hint(me, enemies, items, champions, damage_profiles, class)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.take(@max_hints)
  end

  @doc """
  Klasse eines Champion-Profils (`StaticData.champions/1`): `:tank`, `:ap`, `:ad` oder
  `nil` ohne Profil.
  """
  @spec champion_class(map() | nil) :: :ad | :ap | :tank | nil
  def champion_class(%{tags: ["Tank" | _]}), do: :tank
  def champion_class(%{attack: attack, magic: magic}) when magic > attack, do: :ap
  def champion_class(%{attack: _, magic: _}), do: :ad
  def champion_class(_profile), do: nil

  defp anti_heal_hint(me, enemies, items, class) do
    healers = Enum.filter(enemies, &(&1.champion_id in @healing_champions))

    vampires =
      Enum.filter(enemies, fn enemy ->
        enemy not in healers and Enum.any?(enemy.items, &heal_item?(items, &1))
      end)

    cond do
      Enum.any?(me.items, &(&1 in @anti_heal_items)) ->
        nil

      healers != [] or length(vampires) >= 2 ->
        reasons =
          [
            healers != [] && "#{names(healers)} (Heilung im Kit)",
            vampires != [] && "#{names(vampires)} (Lebensraub-Items)"
          ]
          |> Enum.filter(& &1)
          |> Enum.join(", ")

        hint(:anti_heal, "Anti-Heilung", "Heilung im Gegnerteam: #{reasons}.", class, items)

      true ->
        nil
    end
  end

  defp damage_hint(me, enemies, items, champions, damage_profiles, class) do
    profiles =
      for enemy <- enemies,
          kind = enemy_damage_kind(enemy, champions, damage_profiles),
          do: {enemy, kind}

    known = length(profiles)
    ad = Enum.filter(profiles, &(elem(&1, 1) == :ad))
    ap = Enum.filter(profiles, &(elem(&1, 1) == :ap))
    mixed = Enum.count(profiles, &(elem(&1, 1) == :mixed))

    cond do
      known < @min_known_enemies ->
        nil

      (length(ad) + mixed / 2) / known >= @damage_share ->
        damage_hint(:armor, "Rüstung", "körperlichen", ad, known, me, items, class)

      (length(ap) + mixed / 2) / known >= @damage_share ->
        damage_hint(:magic_resist, "Magieresistenz", "magischen", ap, known, me, items, class)

      true ->
        nil
    end
  end

  defp damage_hint(kind, title, damage, dealers, known, me, items, class) do
    hint = hint(kind, title, "", class, items)

    if hint.item_id && hint.item_id in me.items do
      nil
    else
      reason =
        "#{length(dealers)} von #{known} Gegnern machen überwiegend #{damage} Schaden " <>
          "(#{names(Enum.map(dealers, &elem(&1, 0)))})."

      %{hint | reason: reason}
    end
  end

  @doc """
  Hauptschaden eines Gegners: `:ad`, `:ap`, `:mixed` oder `nil`. Echtes Profil (Meta bzw.
  genug gespeicherte Spiele) vor Riots Einstufung in `champion.json`.
  """
  @spec enemy_damage_kind(Player.t(), map(), EnemyTeamCore.profiles()) :: :ad | :ap | :mixed | nil
  def enemy_damage_kind(enemy, champions, damage_profiles) do
    case EnemyTeamCore.damage_profile(enemy.champion_id, damage_profiles, %{}) do
      %DamageProfile{source: source} = profile when source in [:matches, :meta] ->
        case EnemyTeamCore.damage_kind(profile) do
          :physical -> :ad
          :magic -> :ap
          :mixed -> :mixed
        end

      _no_real_profile ->
        damage_kind(Map.get(champions, enemy.champion_id))
    end
  end

  defp damage_kind(%{attack: attack, magic: magic}) when attack == 0 and magic == 0, do: nil
  defp damage_kind(%{attack: attack, magic: magic}) when attack > magic, do: :ad
  defp damage_kind(%{attack: attack, magic: magic}) when magic > attack, do: :ap
  defp damage_kind(%{attack: _, magic: _}), do: :mixed
  defp damage_kind(_profile), do: nil

  defp hint(kind, title, reason, class, items) do
    item_id = class && get_in(@hint_items, [kind, class])

    case item_id && Map.get(items, item_id) do
      %{name: name, gold: gold} ->
        %Hint{
          kind: kind,
          title: title,
          reason: reason,
          item_id: item_id,
          item_name: name,
          item_gold: gold
        }

      _ ->
        %Hint{kind: kind, title: title, reason: reason}
    end
  end

  defp names(players) do
    players
    |> Enum.map(&(&1.champion_name || &1.champion_id || "?"))
    |> case do
      [single] -> single
      list -> Enum.join(Enum.drop(list, -1), ", ") <> " und " <> List.last(list)
    end
  end

  # ---------------------------------------------------------------------------
  # 5. Jetzt kaufbar
  # ---------------------------------------------------------------------------

  @doc """
  Kaufplan für `target` mit dem Inventar `inventory` (Item-IDs, Duplikate zählen) und
  `gold`: `{Restpreis | nil, komplett kaufbar?, [Purchase]}`. Unbekanntes Item → `{nil, false, []}`.
  """
  @spec purchase_plan(pos_integer() | nil, [pos_integer()], non_neg_integer(), map()) ::
          {non_neg_integer() | nil, boolean(), [Purchase.t()]}
  def purchase_plan(nil, _inventory, _gold, _items), do: {nil, false, []}

  def purchase_plan(target, inventory, gold, items) do
    case Map.get(items, target) do
      nil ->
        {nil, false, []}

      _item ->
        # Das Ziel selbst wird nie als „schon besessen“ verbraucht.
        {node, _inventory} = missing_tree(target, inventory, items, true)

        if node.cost <= gold do
          {node.cost, true, [purchase(node, items)]}
        else
          {purchases, _rest} = affordable(node.children, gold, items)
          {node.cost, false, purchases}
        end
    end
  end

  # Knoten: %{id, cost, children}; besessene Komponenten werden verbraucht (cost 0, keine Kinder).
  defp missing_tree(id, inventory, items, root?) do
    if not root? and id in inventory do
      {%{id: id, cost: 0, children: []}, List.delete(inventory, id)}
    else
      item = Map.get(items, id, %{})
      from = Map.get(item, :from, [])

      {children, inventory} =
        Enum.map_reduce(from, inventory, &missing_tree(&1, &2, items, false))

      base = Map.get(item, :base) || Map.get(item, :gold, 0)
      cost = base + Enum.sum_by(children, & &1.cost)
      {%{id: id, cost: cost, children: Enum.filter(children, &(&1.cost > 0))}, inventory}
    end
  end

  defp affordable(nodes, gold, items) do
    nodes
    |> Enum.sort_by(&{-&1.cost, &1.id})
    |> Enum.reduce({[], gold}, fn node, {acc, left} ->
      if node.cost <= left do
        {acc ++ [purchase(node, items)], left - node.cost}
      else
        {more, left} = affordable(node.children, left, items)
        {acc ++ more, left}
      end
    end)
  end

  defp purchase(node, items),
    do: %Purchase{item_id: node.id, name: item_name(items, node.id), cost: node.cost}

  # ---------------------------------------------------------------------------

  defp finished?(items, id), do: match?(%{finished: true}, Map.get(items, id))

  @doc "Hat das Item Lebensraub/Omnivampir (Data-Dragon-Tags `LifeSteal`/`SpellVamp`)?"
  @spec heal_item?(map(), pos_integer()) :: boolean()
  def heal_item?(items, id) do
    case Map.get(items, id) do
      %{tags: tags} when is_list(tags) -> Enum.any?(tags, &(&1 in @heal_tags))
      _ -> false
    end
  end

  defp item_name(items, id) do
    case Map.get(items, id) do
      %{name: name} when is_binary(name) -> name
      _ -> "Item #{id}"
    end
  end

  defp percent(_part, 0), do: 0.0
  defp percent(part, total), do: Float.round(part / total * 100, 1)
end
