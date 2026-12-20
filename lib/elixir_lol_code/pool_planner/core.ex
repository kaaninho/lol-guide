defmodule ElixirLolCode.PoolPlanner.Core do
  @moduledoc """
  Functional Core des Pool-Planers: Welche 2–3 Champions decken zusammen die meisten
  Gegner deiner Rolle ab? Keine IO – eigene Spiele, Meta-Pickraten und Meta-Duelle kommen
  als Argumente.

  ## 1. Häufige Gegner (`opponents/3`)

  Kandidaten = eigene Lane-Gegner in der Rolle + alle Champions mit Meta-Pickrate in der
  Rolle. Begegnungshäufigkeit (wie die Bann-Häufigkeit der Champion-Auswahl):

      f = (n · 100 + k · Pickrate / 2) / (N + k)      k = #{20}

  n = eigene Spiele gegen ihn, N = eigene Spiele in der Rolle; halbe Pickrate, weil die
  Meta-Pickrate beide Teams zählt. Ohne Meta-Pickraten `f = n / N · 100`. Die
  #{20} häufigsten zählen, Gewicht = f / Σ f.

  ## 2. Matchup-Feld (`cell/4`)

  Score des Pick-Helfers (`PickHelper.Core.pick/1`, unverändert wiederverwendet): eigene
  Bilanz gegen den Gegner gemischt mit dem Meta-Duell (k = 20) plus Comfort. Meta-Duelle
  mit weniger als #{10} Spielen zählen nicht. Ohne eigene Spiele UND ohne Meta-Duell ist
  das Feld unbekannt (`nil`) – es zählt nie als abgedeckt (sonst wäre „keine Daten“ = 50 %).

  ## 3. Abdeckung einer Kombination (`evaluate/2`)

  - Abdeckung = Σ Gewicht der Gegner, gegen die mindestens ein Champion der Kombi
    ≥ #{50.0} % hat (Prozent).
  - Ø bester Pick = Σ Gewicht · bester Score / Σ Gewicht, nur über Gegner mit Daten.
  - Lücken = Gegner unter der Schwelle (häufigste zuerst).
  - Rang: Abdeckung, dann Ø bester Pick.

  ## 4. Kandidaten und Suche (`plan/1`)

  - Pool: Champions mit ≥ #{3} eigenen Spielen in der Rolle (meiste Spiele zuerst, höchstens
    #{12}).
  - Neu: Champions aus den Meta-Duellen gegen die Gegner, die du < #{3}-mal in der Rolle
    gespielt hast; die #{15} mit der besten Einzel-Abdeckung.
  - Beste Kombis der Größe 2 und 3 per vollständiger Suche: nur Pool (höchstens
    C(12, 3) = 220) und mit genau einem neuen Champion (höchstens 15 · C(12, 2) = 990).
  - Lern-Vorschlag je neuem Champion: beste Kombi der Größe min(3, Pool + 1) mit ihm,
    verglichen mit der besten Pool-Kombi der Größe min(3, Pool) – Gewinn in Prozentpunkten
    und die geschlossenen Lücken; nur Gewinn > 0, Top #{3}.

  ## 5. Dünne Daten

  Hinweise, wenn die Rolle keine bzw. weniger als #{1000} gezählte Meta-Spiele hat, wenn
  mehr als #{30} % der Pool-Felder (gewichtet) unbekannt sind, wenn der Pool weniger als 2
  Champions hat und wenn du weniger als #{20} Spiele in der Rolle hast.

  Champion-Namen werden ohne Groß-/Kleinschreibung verglichen.
  """

  alias ElixirLolCode.Champions.Core, as: ChampionsCore
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Meta.Blend.Core, as: Blend
  alias ElixirLolCode.Meta.MatchupView
  alias ElixirLolCode.PickHelper.Core, as: PickCore
  alias ElixirLolCode.PoolPlanner.{Candidate, Cell, Combo, Opponent, Plan}

  @opponent_limit 20
  @meta_min_games 10
  @threshold 50.0
  @pool_min_games 3
  @pool_limit 12
  @new_limit 15
  @combo_list 3
  @learn_limit 3
  @thin_meta_games 1000
  @thin_unknown_share 0.3
  @thin_role_games 20

  @roles ~w(TOP JUNGLE MIDDLE BOTTOM UTILITY)

  @type games :: [PlayerGame.t()]
  @type names :: %{optional(String.t()) => String.t()}

  @doc "Konstanten des Pool-Planers (für Anzeige und Tests)."
  @spec params() :: map()
  def params do
    %{
      opponent_limit: @opponent_limit,
      meta_min_games: @meta_min_games,
      threshold: @threshold,
      pool_min_games: @pool_min_games,
      pool_limit: @pool_limit,
      new_limit: @new_limit,
      thin_meta_games: @thin_meta_games,
      thin_unknown_share: @thin_unknown_share,
      thin_role_games: @thin_role_games
    }
  end

  @doc """
  Rolle des Planers: `{rolle, quelle}` – gewählte Rolle (`:chosen`), sonst die Hauptrolle
  aus den eigenen Spielen (`:main_role`), sonst `{nil, nil}`.
  """
  @spec role(games(), String.t() | nil) :: {String.t() | nil, :chosen | :main_role | nil}
  def role(_games, chosen) when chosen in @roles, do: {chosen, :chosen}

  def role(games, _chosen) do
    case PickCore.role(games, nil, nil, nil) do
      {role, :main_role} -> {role, :main_role}
      _ -> {nil, nil}
    end
  end

  # ---------------------------------------------------------------------------
  # Gegner
  # ---------------------------------------------------------------------------

  @doc """
  Häufige Gegner in `role` (Formel siehe Moduldoku), häufigste zuerst, höchstens
  #{@opponent_limit}. `pick_rates`: `%{champion => Meta-Pickrate in Prozent}`.
  """
  @spec opponents(games(), String.t() | nil, %{optional(String.t()) => number()}) ::
          [Opponent.t()]
  def opponents(_games, nil, _pick_rates), do: []

  def opponents(games, role, pick_rates) do
    in_role = games |> playable() |> Enum.filter(&(&1.team_position == role))
    role_games = length(in_role)

    own =
      in_role
      |> Enum.filter(&is_binary(&1.opponent_champion_name))
      |> Enum.group_by(&key(&1.opponent_champion_name))
      |> Map.new(fn {k, [first | _] = list} ->
        {k, {first.opponent_champion_name, length(list)}}
      end)

    rates =
      for {champion, rate} <- pick_rates, is_binary(champion), is_number(rate), into: %{} do
        {key(champion), {champion, rate * 1.0}}
      end

    k = Blend.k()

    (Map.keys(own) ++ Map.keys(rates))
    |> Enum.uniq()
    |> Enum.map(fn id ->
      {name, n} = Map.get(own, id, {nil, 0})
      {meta_name, rate} = Map.get(rates, id, {nil, nil})

      frequency =
        cond do
          rates != %{} -> (n * 100 + k * (rate || 0.0) / 2) / (role_games + k)
          role_games > 0 -> n * 100 / role_games
          true -> 0.0
        end

      %Opponent{
        champion: meta_name || name,
        own_games: n,
        pick_rate: rate,
        frequency: frequency
      }
    end)
    |> Enum.filter(&(&1.frequency > 0))
    |> Enum.sort_by(&{-&1.frequency, key(&1.champion)})
    |> Enum.take(@opponent_limit)
    |> with_weights()
  end

  defp with_weights(opponents) do
    total = opponents |> Enum.map(& &1.frequency) |> Enum.sum()

    Enum.map(opponents, fn o ->
      %{o | frequency: Float.round(o.frequency, 1), weight: o.frequency / total}
    end)
  end

  # ---------------------------------------------------------------------------
  # Plan
  # ---------------------------------------------------------------------------

  @doc """
  Pool-Plan für `role`. Eingabe:

  - `games`: eigene Spiele, `role`, `role_source`
  - `opponents`: Ergebnis von `opponents/3`
  - `meta_matchups`: Meta-Duelle gegen diese Gegner in der Rolle (`Meta.matchups_against/2`,
    flach zusammengefügt)
  - `meta_games`: gezählte Meta-Spiele der Rolle (Hinweis bei dünnen Daten)
  """
  @spec plan(%{
          required(:games) => games(),
          required(:role) => String.t() | nil,
          optional(:role_source) => :chosen | :main_role | nil,
          required(:opponents) => [Opponent.t()],
          optional(:meta_matchups) => [MatchupView.t()],
          optional(:meta_games) => non_neg_integer()
        }) :: Plan.t()
  def plan(%{role: nil} = input),
    do: %Plan{role: nil, role_source: nil, meta_games: Map.get(input, :meta_games, 0)}

  def plan(%{games: games, role: role, opponents: opponents} = input) do
    meta_matchups = Map.get(input, :meta_matchups, [])
    meta_games = Map.get(input, :meta_games, 0)
    in_role = games |> playable() |> Enum.filter(&(&1.team_position == role))
    meta = Map.new(meta_matchups, &{{key(&1.champion), key(&1.opponent)}, &1})

    context = %{
      role: role,
      opponents: opponents,
      meta: meta,
      versus: versus_index(in_role),
      baseline: PickCore.baseline(in_role, role)
    }

    by_champion =
      in_role
      |> Enum.filter(&is_binary(&1.champion_name))
      |> Enum.group_by(&key(&1.champion_name))

    pool =
      by_champion
      |> Enum.filter(fn {_k, list} -> length(list) >= @pool_min_games end)
      |> Enum.sort_by(fn {k, list} -> {-length(list), k} end)
      |> Enum.take(@pool_limit)
      |> Enum.map(fn {_k, [first | _] = list} ->
        candidate(first.champion_name, :pool, record(list), context)
      end)

    pool_keys = MapSet.new(pool, &key(&1.champion))

    new =
      meta_matchups
      |> Enum.uniq_by(&key(&1.champion))
      |> Enum.reject(&MapSet.member?(pool_keys, key(&1.champion)))
      |> Enum.map(fn view ->
        own = by_champion |> Map.get(key(view.champion), []) |> record()
        candidate(view.champion, :new, own, context)
      end)
      |> Enum.filter(&(&1.own_games < @pool_min_games and &1.average != nil))
      |> Enum.sort_by(&{-&1.coverage, -(&1.average || 0.0), key(&1.champion)})
      |> Enum.take(@new_limit)

    # Suche auf Score-Vektoren (je Kandidat ein Score je Gegner, in Gegner-Reihenfolge);
    # als `Combo` ausgearbeitet werden nur die angezeigten Kombis.
    weights = Enum.map(opponents, & &1.weight)
    pool = Enum.map(pool, &{&1, vector(&1, opponents)})
    new = Enum.map(new, &{&1, vector(&1, opponents)})

    pool_all = %{2 => search(pool, [], 2, weights), 3 => search(pool, [], 3, weights)}
    new_all = %{2 => search(pool, new, 2, weights), 3 => search(pool, new, 3, weights)}

    hints = hints(meta_games, Enum.map(pool, &elem(&1, 0)), opponents, length(in_role))

    %Plan{
      role: role,
      role_source: Map.get(input, :role_source),
      threshold: @threshold,
      meta_games: meta_games,
      opponents: opponents,
      candidates: Enum.map(pool ++ new, &elem(&1, 0)),
      pool_combos: Map.new(pool_all, fn {size, list} -> {size, top(list, opponents)} end),
      new_combos: Map.new(new_all, fn {size, list} -> {size, top(list, opponents)} end),
      learn: learn(pool, new, opponents, weights, pool_all, new_all),
      hints: Enum.map(hints, &elem(&1, 1)),
      thin?: Enum.any?(hints, &(elem(&1, 0) == :thin))
    }
  end

  # Kombis der Größe `size` als `{abdeckung, ø, kandidaten, neuer}`: ohne `new` nur aus dem
  # Pool, sonst je genau ein neuer Champion plus `size - 1` aus dem Pool. Beste zuerst.
  defp search(pool, [], size, weights) do
    pool |> combinations(size) |> Enum.map(&quick(&1, nil, weights)) |> rank()
  end

  defp search(pool, new, size, weights) do
    rests = combinations(pool, size - 1)

    for {candidate, _vector} = n <- new, rest <- rests do
      quick(rest ++ [n], candidate.champion, weights)
    end
    |> rank()
  end

  defp quick(members, new, weights) do
    best = members |> Enum.map(&elem(&1, 1)) |> Enum.reduce(&max_vector/2)
    {coverage, average} = score(best, weights)
    {coverage, average, Enum.map(members, &elem(&1, 0)), new}
  end

  defp max_vector(a, b), do: Enum.zip_with(a, b, &max_score/2)

  defp max_score(nil, b), do: b
  defp max_score(a, nil), do: a
  defp max_score(a, b), do: max(a, b)

  defp score(best, weights) do
    {covered, known, sum} =
      best
      |> Enum.zip(weights)
      |> Enum.reduce({0.0, 0.0, 0.0}, fn
        {nil, _w}, acc -> acc
        {s, w}, {c, k, t} when s >= @threshold -> {c + w, k + w, t + w * s}
        {s, w}, {c, k, t} -> {c, k + w, t + w * s}
      end)

    {covered * 100, if(known > 0, do: sum / known)}
  end

  defp vector(%Candidate{cells: cells}, opponents) do
    Enum.map(opponents, fn o ->
      case Map.get(cells, key(o.champion)) do
        %Cell{score: score} -> score
        nil -> nil
      end
    end)
  end

  defp rank(list) do
    Enum.sort_by(list, fn {coverage, average, members, _new} ->
      {-coverage, -(average || 0.0), Enum.map(members, & &1.champion)}
    end)
  end

  defp top(ranked, opponents) do
    ranked |> Enum.take(@combo_list) |> Enum.map(&materialize(&1, opponents))
  end

  defp materialize({_coverage, _average, members, new}, opponents),
    do: %{evaluate(members, opponents) | new: new}

  defp learn(_pool, [], _opponents, _weights, _pool_all, _new_all), do: []

  defp learn(pool, new, opponents, weights, pool_all, new_all) do
    pool_size = length(pool)
    size = min(3, pool_size + 1)

    base =
      case pool_size do
        0 -> evaluate([], opponents)
        1 -> evaluate(Enum.map(pool, &elem(&1, 0)), opponents)
        _ -> pool_all |> Map.fetch!(min(3, pool_size)) |> hd() |> materialize(opponents)
      end

    ranked = Map.get_lazy(new_all, size, fn -> search(pool, new, size, weights) end)

    ranked
    |> Enum.uniq_by(fn {_coverage, _average, _members, n} -> n end)
    |> Enum.filter(fn {coverage, _average, _members, _n} -> coverage > base.coverage end)
    |> Enum.take(@learn_limit)
    |> Enum.map(fn entry ->
      combo = materialize(entry, opponents)
      gaps = MapSet.new(combo.gaps, &key/1)

      %{
        combo
        | gain: Float.round(combo.coverage - base.coverage, 1),
          closes: Enum.reject(base.gaps, &MapSet.member?(gaps, key(&1)))
      }
    end)
    |> Enum.filter(&(&1.gain > 0))
  end

  @doc """
  Bewertet eine Kombination aus Kandidaten gegen `opponents` (Formeln siehe Moduldoku).
  `new` bleibt `nil` – das setzt die Suche.
  """
  @spec evaluate([Candidate.t()], [Opponent.t()]) :: Combo.t()
  def evaluate(candidates, opponents) do
    rows =
      Enum.map(opponents, fn o ->
        k = key(o.champion)

        best =
          candidates
          |> Enum.flat_map(fn c ->
            case Map.get(c.cells, k) do
              %Cell{score: score} when is_number(score) -> [{score, c.champion}]
              _ -> []
            end
          end)
          |> Enum.max_by(&elem(&1, 0), fn -> nil end)

        {o, k, best}
      end)

    covered = for {o, _k, {score, _}} <- rows, score >= @threshold, do: o.weight
    known = for {o, _k, {score, _}} <- rows, do: {o.weight, score}
    known_weight = Enum.reduce(known, 0.0, fn {w, _s}, acc -> acc + w end)

    %Combo{
      champions: Enum.map(candidates, & &1.champion),
      coverage: Float.round(Enum.reduce(covered, 0.0, &+/2) * 100, 1),
      average:
        if(known_weight > 0,
          do: Float.round(Enum.sum(for({w, s} <- known, do: w * s)) / known_weight, 1)
        ),
      best: for({_o, k, {_s, champion}} <- rows, into: %{}, do: {k, champion}),
      gaps:
        for(
          {o, _k, best} <- rows,
          match?(nil, best) or elem(best, 0) < @threshold,
          do: o.champion
        )
    }
  end

  # ---------------------------------------------------------------------------
  # Kandidaten und Felder
  # ---------------------------------------------------------------------------

  defp candidate(champion, kind, {wins, games}, context) do
    cells =
      Map.new(context.opponents, fn o ->
        {key(o.champion), cell(champion, o.champion, {wins, games}, context)}
      end)

    alone =
      evaluate([%Candidate{champion: champion, kind: kind, cells: cells}], context.opponents)

    %Candidate{
      champion: champion,
      kind: kind,
      own_wins: wins,
      own_games: games,
      cells: cells,
      coverage: alone.coverage,
      average: alone.average
    }
  end

  @doc """
  Feld `champion` gegen `opponent` (siehe Moduldoku). `champion_record` = eigene Bilanz mit
  dem Champion in der Rolle; `context` mit `role`, `meta` (`%{{champ_key, opp_key} =>
  MatchupView}`), `versus` (`%{{champ_key, opp_key} => {siege, spiele}}`), `baseline`.
  """
  @spec cell(String.t(), String.t(), {non_neg_integer(), non_neg_integer()}, map()) :: Cell.t()
  def cell(champion, opponent, champion_record, context) do
    pair = {key(champion), key(opponent)}
    {wins, games} = Map.get(context.versus, pair, {0, 0})

    view =
      case Map.get(context.meta, pair) do
        %{games: g, win_rate: rate} = v when g >= @meta_min_games and is_number(rate) -> v
        _ -> nil
      end

    base = %Cell{champion: champion, opponent: opponent, own_wins: wins, own_games: games}

    cond do
      elem(pair, 0) == elem(pair, 1) ->
        base

      games == 0 and is_nil(view) ->
        base

      true ->
        pick =
          PickCore.pick(%{
            champion: champion,
            opponent: opponent,
            role: context.role,
            versus: {wins, games},
            champion_record: champion_record,
            baseline: context.baseline,
            meta: view
          })

        %{
          base
          | score: pick.score,
            meta_win_rate: pick.meta_win_rate,
            meta_games: pick.meta_games
        }
    end
  end

  defp versus_index(in_role) do
    in_role
    |> Enum.filter(&(is_binary(&1.champion_name) and is_binary(&1.opponent_champion_name)))
    |> Enum.group_by(&{key(&1.champion_name), key(&1.opponent_champion_name)})
    |> Map.new(fn {pair, list} -> {pair, record(list)} end)
  end

  # ---------------------------------------------------------------------------
  # Hinweise und Kurzfazit
  # ---------------------------------------------------------------------------

  defp hints(meta_games, pool, opponents, role_games) do
    [
      cond do
        meta_games == 0 ->
          {:thin,
           "Keine Meta-Daten für die Rolle – Gegner und Matchups nur aus deinen Spielen, neue Champions können nicht bewertet werden."}

        meta_games < @thin_meta_games ->
          {:thin,
           "Wenig Meta-Daten für die Rolle (#{meta_games} Spiele) – Pickraten und Duelle sind grob."}

        true ->
          nil
      end,
      unknown_hint(pool, opponents),
      if(length(pool) < 2,
        do:
          {:pool,
           "Dein Pool in der Rolle hat #{pool_count(length(pool))} mit mindestens #{@pool_min_games} Spielen – zu wenig für Kombis nur aus dem Pool."}
      ),
      if(role_games < @thin_role_games and opponents != [],
        do:
          {:thin,
           "Nur #{role_games} eigene Spiele in der Rolle – die Gegner-Häufigkeit kommt vor allem aus der Meta."}
      )
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp pool_count(0), do: "keinen Champion"
  defp pool_count(1), do: "nur einen Champion"
  defp pool_count(n), do: "#{n} Champions"

  defp unknown_hint([], _opponents), do: nil
  defp unknown_hint(_pool, []), do: nil

  defp unknown_hint(pool, opponents) do
    unknown =
      for c <- pool, o <- opponents, reduce: 0.0 do
        acc ->
          case Map.get(c.cells, key(o.champion)) do
            %Cell{score: nil} -> acc + o.weight
            _ -> acc
          end
      end

    share = unknown / length(pool)

    if share > @thin_unknown_share,
      do:
        {:thin,
         "Für #{round(share * 100)} % der Duelle deines Pools fehlen Daten – sie zählen nicht als abgedeckt."}
  end

  @doc """
  Kurzfazit für die Kachel im Überblick: Teile `[%{tone, text}]` wie `Insights.Summary`.
  `names` = `%{id => Anzeigename}`.
  """
  @spec summary(Plan.t() | nil, names()) :: [%{tone: atom(), text: String.t()}]
  def summary(nil, _names), do: [%{tone: :neutral, text: "Pool-Planer wird berechnet …"}]

  def summary(%Plan{role: nil}, _names),
    do: [%{tone: :neutral, text: "Keine Rolle mit eigenen Spielen."}]

  def summary(%Plan{opponents: []}, _names),
    do: [%{tone: :neutral, text: "Keine Gegner-Daten für die Rolle."}]

  def summary(%Plan{} = plan, names) do
    best = best_pool_combo(plan)

    [
      combo_part(best, names),
      best && best.gaps != [] &&
        %{tone: :negative, text: "Lücken: " <> join_names(Enum.take(best.gaps, 3), names)},
      case plan.learn do
        [first | _] ->
          %{tone: :positive, text: "Lerne #{name(first.new, names)}: +#{pct(first.gain)}"}

        [] ->
          nil
      end,
      plan.thin? && %{tone: :neutral, text: "dünne Daten"}
    ]
    |> Enum.filter(&is_map/1)
  end

  @doc "Beste Kombi nur aus dem Pool: Trio, sonst Duo, sonst `nil`."
  @spec best_pool_combo(Plan.t()) :: Combo.t() | nil
  def best_pool_combo(%Plan{pool_combos: combos}) do
    List.first(Map.get(combos, 3, [])) || List.first(Map.get(combos, 2, []))
  end

  defp combo_part(nil, _names),
    do: %{
      tone: :neutral,
      text: "Zu wenige Pool-Champions (≥ #{@pool_min_games} Spiele) für eine Kombi"
    }

  defp combo_part(%Combo{} = combo, names) do
    label = if length(combo.champions) == 3, do: "Bestes Trio", else: "Bestes Duo"

    tone =
      cond do
        combo.coverage >= 70 -> :positive
        combo.coverage < 50 -> :negative
        true -> :neutral
      end

    %{
      tone: tone,
      text: "#{label}: #{join_names(combo.champions, names)} deckt #{pct(combo.coverage)} ab"
    }
  end

  @doc """
  Satz eines Lern-Vorschlags, z. B. „Lerne Malphite: schließt Lücken gegen Yasuo, Yone,
  Zed (+18 % Abdeckung)“.
  """
  @spec learn_text(Combo.t(), names()) :: String.t()
  def learn_text(%Combo{new: new, gain: gain, closes: closes}, names) do
    gaps =
      case closes do
        [] -> "verbessert die Abdeckung"
        list -> "schließt Lücken gegen " <> join_names(Enum.take(list, 4), names)
      end

    "Lerne #{name(new, names)}: #{gaps} (+#{pct(gain)} Abdeckung)"
  end

  defp join_names(champions, names), do: Enum.map_join(champions, ", ", &name(&1, names))

  defp name(champion, names) do
    Map.get(names, champion) ||
      Enum.find_value(names, fn {id, label} -> if key(id) == key(champion), do: label end) ||
      ChampionsCore.humanize(champion)
  end

  defp pct(value), do: "#{round(value)} %"

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  @doc "Alle Teilmengen der Größe `k` (Reihenfolge wie in `list`)."
  @spec combinations(list(), non_neg_integer()) :: [list()]
  def combinations(_list, 0), do: [[]]
  def combinations([], _k), do: []

  def combinations([head | tail], k),
    do: Enum.map(combinations(tail, k - 1), &[head | &1]) ++ combinations(tail, k)

  defp record(games), do: {Enum.count(games, & &1.win), length(games)}

  defp playable(games), do: Enum.reject(games, & &1.remake)

  defp key(name) when is_binary(name), do: String.downcase(name)
  defp key(_name), do: nil
end
