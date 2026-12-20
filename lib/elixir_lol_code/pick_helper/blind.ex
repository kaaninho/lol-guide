defmodule ElixirLolCode.PickHelper.Blind do
  @moduledoc """
  Functional Core des Blind-Picks: Welcher Champion, solange der Lane-Gegner noch unbekannt
  ist? Keine IO – eigene Spiele, Meta-Pickraten und Meta-Duelle kommen als Argumente
  (Shell: `PickHelper.blind/2`; genutzt von der Champion-Auswahl und vom Pick-Helfer der
  Erkenntnisse).

  ## Gegner-Verteilung (`opponents/4`)

  Zwei Quellen je Gegner `o` in der Rolle:

  - Meta: Pickrate `r_o` (Silber/Gold) der #{15} häufigsten Champions der Rolle (nach dem
    Ausschluss), auf 1 normiert: `m_o = r_o / Σ r`
  - eigene Begegnungen: `n_o` Spiele gegen ihn von `N` Spielen in der Rolle (mit bekanntem
    Gegner)

  Gemischt wie die Bann-Häufigkeit (die Meta zählt wie k = #{20} zusätzliche Spiele):

      p_o = (n_o + k · m_o) / (N + k)

  Ohne Meta-Pickraten nur `n_o / N`, ohne eigene Spiele nur `m_o`. Gebannte und gepickte
  Champions (beide Teams) fallen vorher weg. Die #{15} wahrscheinlichsten bleiben und werden
  auf 100 % renormalisiert.

  ## Kandidaten (`build/1`)

  Die #{10} meistgespielten eigenen Champions der Rolle (ohne nicht wählbare). Je Gegner das
  Duell `w_o` = Matchup-Wert des Pick-Helfers (`PickHelper.Core.pick/1`: eigene Bilanz gegen
  ihn gemischt mit dem Meta-Duell, k = 20; ohne Meta-Daten 50 % als Ersatz; Mirror 50 %).

      Erwartungswert   E      = Σ p_o · w_o
      Streuung         s      = √(Σ p_o · (w_o − E)²)
      Score                   = E + Comfort (Pick-Helfer, eigene Stärke auf dem Champion)
      schlechtestes Duell     = kleinstes w_o unter Gegnern mit p_o ≥ #{3.0} %
      Strafe                  = #{0.4} · max(0, 50 − schlechtestes Duell)
      Sicherheit (Rang)       = Score − Strafe

  Beispiel: E = 53 %, Comfort +1, schlechtestes Duell 44 % → Strafe 2,4 → Rang 51,6.
  Ein Champion mit E = 52 % und schlechtestem Duell 49 % (Rang 51,6) ist damit gleich sicher
  wie einer mit höherem Schnitt, aber einem klaren Konter.

  `coverage` = Anteil der Gegner-Wahrscheinlichkeit mit echten Daten (eigene Spiele oder
  Meta-Duell); bei wenig Abdeckung sagt die Begründung das dazu.
  """

  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Meta.MatchupView
  alias ElixirLolCode.PickHelper.Blind.{Duel, Opponent, Pick, Result}
  alias ElixirLolCode.PickHelper.Core, as: PickScore

  # Gegner-Verteilung: so viele Meta-Champions/Gegner, Meta-Gewicht in „Spielen“.
  @opponent_limit 15
  @meta_k 20
  # Schlechtestes Duell nur unter Gegnern mit mindestens dieser Wahrscheinlichkeit (Prozent).
  @likely_min 3.0
  # Strafe je Prozentpunkt, den das schlechteste Duell unter 50 % liegt.
  @worst_weight 0.4
  # Kandidaten aus dem eigenen Pool.
  @pool_limit 10
  # So viele Gegner nennt die Vorhersage.
  @prediction_limit 3
  # Unter dieser Datenabdeckung (Prozent) warnt die Begründung.
  @thin_coverage 50.0
  # Ab so vielen Punkten nennt die Begründung den Comfort-Zuschlag.
  @comfort_note 1.0

  @prior 50.0

  @role_labels %{
    "TOP" => "Top",
    "JUNGLE" => "Jungle",
    "MIDDLE" => "Mid",
    "BOTTOM" => "Bot",
    "UTILITY" => "Support"
  }

  @type names :: %{optional(String.t()) => String.t()}

  @doc """
  Konstanten: `%{opponent_limit, meta_k, likely_min, worst_weight, pool_limit,
  prediction_limit}`.
  """
  @spec params() :: map()
  def params do
    %{
      opponent_limit: @opponent_limit,
      meta_k: @meta_k,
      likely_min: @likely_min,
      worst_weight: @worst_weight,
      pool_limit: @pool_limit,
      prediction_limit: @prediction_limit
    }
  end

  # ---------------------------------------------------------------------------
  # Gegner-Verteilung
  # ---------------------------------------------------------------------------

  @doc """
  Wahrscheinliche Lane-Gegner in `role` (Formel siehe Moduldoku), wahrscheinlichster zuerst,
  Summe 100 %. `pick_rates`: `%{champion => Meta-Pickrate in Prozent}`; `excluded`:
  gebannte/gepickte Champions (Vergleich ohne Groß-/Kleinschreibung und Sonderzeichen).
  """
  @spec opponents([PlayerGame.t()], String.t() | nil, %{optional(String.t()) => number()}, [
          String.t()
        ]) :: [Opponent.t()]
  def opponents(_games, nil, _pick_rates, _excluded), do: []

  def opponents(games, role, pick_rates, excluded) do
    excluded = MapSet.new(excluded, &key/1)
    keep? = &(not MapSet.member?(excluded, key(&1)))

    own =
      games
      |> playable()
      |> Enum.filter(&(&1.team_position == role and is_binary(&1.opponent_champion_name)))
      |> Enum.group_by(&key(&1.opponent_champion_name))
      |> Map.new(fn {k, [first | _] = list} ->
        {k, {first.opponent_champion_name, length(list)}}
      end)

    total = own |> Map.values() |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    meta =
      pick_rates
      |> Enum.filter(fn {champion, rate} ->
        is_binary(champion) and is_number(rate) and rate > 0 and keep?.(champion)
      end)
      |> Enum.sort_by(fn {champion, rate} -> {-rate, champion} end)
      |> Enum.take(@opponent_limit)

    meta_sum = meta |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    meta_by_key = Map.new(meta, fn {champion, rate} -> {key(champion), {champion, rate}} end)

    (Map.keys(own) ++ Map.keys(meta_by_key))
    |> Enum.uniq()
    |> Enum.map(fn k ->
      {own_name, n} = Map.get(own, k, {nil, 0})
      {meta_name, rate} = Map.get(meta_by_key, k, {nil, nil})
      share = if rate, do: rate / meta_sum, else: 0.0

      weight =
        cond do
          meta == [] -> n / total
          total == 0 -> share
          true -> (n + @meta_k * share) / (total + @meta_k)
        end

      %Opponent{
        champion: meta_name || own_name,
        probability: weight,
        meta_pick_rate: rate && Float.round(rate * 1.0, 1),
        own_games: n
      }
    end)
    |> Enum.filter(&(keep?.(&1.champion) and &1.probability > 0))
    |> Enum.sort_by(&{-&1.probability, -&1.own_games, &1.champion})
    |> Enum.take(@opponent_limit)
    |> renormalize()
  end

  defp renormalize([]), do: []

  defp renormalize(opponents) do
    sum = opponents |> Enum.map(& &1.probability) |> Enum.sum()
    Enum.map(opponents, &%{&1 | probability: Float.round(&1.probability * 100 / sum, 1)})
  end

  # ---------------------------------------------------------------------------
  # Kandidaten
  # ---------------------------------------------------------------------------

  @doc """
  Blind-Pick-Hilfe (Formeln siehe Moduldoku). Eingabe:

  - `games`: eigene Spiele, `role`, optional `role_source`
  - `opponents`: Verteilung aus `opponents/4`
  - `meta_against`: `%{gegner => [MatchupView]}` – alle Meta-Duelle gegen jeden Gegner in
    der Rolle (`Meta.matchups_against/2`)
  - `unavailable`: nicht wählbare Champions (fallen aus den Kandidaten)
  - `focus`: gehoverter/gewählter Champion oder `nil` (eigene Bewertung + Satz)
  - `names`: `%{id => Anzeigename}`; `meta?`: Meta-Pickraten vorhanden
  """
  @spec build(map()) :: Result.t()
  def build(%{role: nil} = input),
    do: %Result{role_source: Map.get(input, :role_source)}

  def build(%{games: games, role: role} = input) do
    opponents = Map.get(input, :opponents, [])
    names = Map.get(input, :names, %{})
    unavailable = input |> Map.get(:unavailable, []) |> MapSet.new(&key/1)
    in_role = games |> playable() |> Enum.filter(&(&1.team_position == role))

    ctx = %{
      in_role: in_role,
      role: role,
      opponents: opponents,
      meta: index_meta(Map.get(input, :meta_against, %{})),
      baseline: PickScore.baseline(in_role, role),
      names: names
    }

    picks =
      if opponents == [] do
        []
      else
        in_role
        |> Enum.filter(&is_binary(&1.champion_name))
        |> Enum.group_by(&key(&1.champion_name))
        |> Enum.reject(fn {k, _} -> MapSet.member?(unavailable, k) end)
        |> Enum.sort_by(fn {k, list} -> {-length(list), k} end)
        |> Enum.take(@pool_limit)
        |> Enum.map(fn {_k, [first | _]} -> evaluate(first.champion_name, ctx) end)
        |> Enum.sort_by(&{-&1.safe, -&1.champion_games, &1.champion})
      end

    focus = focus(input[:focus], picks, ctx)

    %Result{
      role: role,
      role_source: Map.get(input, :role_source),
      opponents: opponents,
      picks: picks,
      prediction: prediction(opponents, names),
      focus: focus,
      focus_text: focus && focus_text(focus, names),
      meta?: Map.get(input, :meta?, false)
    }
  end

  defp focus(champion, picks, ctx) when is_binary(champion) and champion != "" do
    cond do
      ctx.opponents == [] -> nil
      pick = Enum.find(picks, &(key(&1.champion) == key(champion))) -> pick
      true -> evaluate(champion, ctx)
    end
  end

  defp focus(_champion, _picks, _ctx), do: nil

  @doc """
  Bewertung eines Champions über die Gegner-Verteilung (siehe Moduldoku). `ctx`: `in_role`
  (eigene Spiele in der Rolle), `role`, `opponents`, `meta` (`%{{kandidat, gegner} =>
  MatchupView}` mit normierten Schlüsseln, siehe `index_meta/1`), `baseline`, `names`.
  """
  @spec evaluate(String.t(), map()) :: Pick.t()
  def evaluate(champion, ctx) do
    own = Enum.filter(ctx.in_role, &same?(&1.champion_name, champion))
    duels = Enum.map(ctx.opponents, &duel(champion, &1, ctx))
    total = duels |> Enum.map(& &1.probability) |> Enum.sum()

    expected = weighted(duels, total, & &1.win_rate)
    variance = weighted(duels, total, &:math.pow(&1.win_rate - expected, 2))
    coverage = duels |> Enum.filter(& &1.data?) |> Enum.map(& &1.probability) |> Enum.sum()

    worst =
      duels
      |> Enum.filter(&(&1.probability >= @likely_min))
      |> Enum.sort_by(&{&1.win_rate, -&1.probability})
      |> List.first()

    comfort = PickScore.comfort(Enum.count(own, & &1.win), length(own), ctx.baseline)
    score = expected + comfort
    penalty = if worst, do: @worst_weight * max(0.0, @prior - worst.win_rate), else: 0.0

    pick = %Pick{
      champion: champion,
      expected: Float.round(expected, 1),
      comfort: comfort,
      score: Float.round(score, 1),
      safe: Float.round(score - penalty, 1),
      penalty: Float.round(penalty, 1),
      worst: worst,
      spread: Float.round(:math.sqrt(variance), 1),
      coverage: Float.round(min(coverage * 1.0, 100.0), 1),
      champion_wins: Enum.count(own, & &1.win),
      champion_games: length(own),
      duels: duels
    }

    %{pick | reason: reason(pick, ctx.role, length(duels), ctx.names)}
  end

  defp duel(champion, %Opponent{} = opponent, ctx) do
    if key(champion) == key(opponent.champion) do
      %Duel{
        opponent: opponent.champion,
        probability: opponent.probability,
        win_rate: @prior,
        data?: true
      }
    else
      view = Map.get(ctx.meta, {key(champion), key(opponent.champion)})
      versus = PickScore.versus(ctx.in_role, champion, opponent.champion, ctx.role)

      scored =
        PickScore.pick(%{
          champion: champion,
          opponent: opponent.champion,
          role: ctx.role,
          versus: versus,
          champion_record: {0, 0},
          baseline: nil,
          meta: view
        })

      %Duel{
        opponent: opponent.champion,
        probability: opponent.probability,
        win_rate: scored.score,
        own_wins: scored.own_wins,
        own_games: scored.own_games,
        meta_win_rate: scored.meta_win_rate,
        meta_games: scored.meta_games,
        data?: scored.own_games > 0 or not is_nil(scored.meta_win_rate)
      }
    end
  end

  defp weighted(_duels, total, _fun) when total <= 0, do: @prior * 1.0

  defp weighted(duels, total, fun),
    do: (duels |> Enum.map(&(&1.probability * fun.(&1))) |> Enum.sum()) / total

  @doc """
  Meta-Duelle `%{gegner => [MatchupView]}` → `%{{kandidat, gegner} => MatchupView}` mit
  normierten Namen (siehe `key/1`).
  """
  @spec index_meta(%{optional(String.t()) => [MatchupView.t()]}) :: map()
  def index_meta(meta_against) do
    for {opponent, views} <- meta_against, %MatchupView{} = view <- views, into: %{} do
      {{key(view.champion), key(opponent)}, view}
    end
  end

  # ---------------------------------------------------------------------------
  # Texte
  # ---------------------------------------------------------------------------

  @doc """
  „Wahrscheinlich gegen dich: Ahri 12 %, Yone 9 %, Sylas 8 %“ (die #{@prediction_limit}
  wahrscheinlichsten) oder `nil` ohne Gegner.
  """
  @spec prediction([Opponent.t()], names()) :: String.t() | nil
  def prediction([], _names), do: nil

  def prediction(opponents, names) do
    list =
      opponents
      |> Enum.take(@prediction_limit)
      |> Enum.map_join(", ", &"#{name(names, &1.champion)} #{whole(&1.probability)}")

    "Wahrscheinlich gegen dich: " <> list
  end

  @doc """
  Satz zum gehoverten/gewählten Champion: „Mit Lux: schlimmster wahrscheinlicher Gegner
  Kassadin 44 %, Ø 52 %“.
  """
  @spec focus_text(Pick.t(), names()) :: String.t()
  def focus_text(%Pick{worst: nil} = pick, names),
    do:
      "Mit #{name(names, pick.champion)}: Ø #{whole(pick.expected)} gegen die wahrscheinlichen Gegner"

  def focus_text(%Pick{worst: worst} = pick, names) do
    "Mit #{name(names, pick.champion)}: schlimmster wahrscheinlicher Gegner " <>
      "#{name(names, worst.opponent)} #{whole(worst.win_rate)}, Ø #{whole(pick.expected)}"
  end

  defp reason(pick, role, count, names) do
    label = Map.get(@role_labels, role, role)

    against =
      if count == 1,
        do: "gegen den häufigsten #{label}-Gegner",
        else: "gegen die #{count} häufigsten #{label}-Gegner"

    worst =
      if pick.worst,
        do:
          ", schlechtestes Duell #{whole(pick.worst.win_rate)} " <>
            "(gegen #{name(names, pick.worst.opponent)})",
        else: ""

    comfort =
      if abs(pick.comfort) >= @comfort_note,
        do: " · Comfort #{signed(pick.comfort)}",
        else: ""

    thin =
      if pick.coverage < @thin_coverage,
        do: " · nur #{whole(pick.coverage)} der Gegner mit Daten",
        else: ""

    "#{name(names, pick.champion)}: Ø #{whole(pick.expected)} #{against}#{worst}#{comfort}#{thin}"
  end

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  @doc "Vergleichsschlüssel für Champion-Namen (klein, nur Buchstaben/Ziffern)."
  @spec key(String.t() | nil) :: String.t() | nil
  def key(name) when is_binary(name),
    do: name |> String.downcase() |> String.replace(~r/[^a-z0-9]/u, "")

  def key(_name), do: nil

  defp same?(a, b) when is_binary(a) and is_binary(b), do: key(a) == key(b)
  defp same?(_a, _b), do: false

  defp playable(games), do: Enum.reject(games, & &1.remake)

  defp name(names, id), do: Map.get(names, id, id)

  defp whole(value) when value > 0 and value < 1, do: "< 1 %"
  defp whole(value), do: "#{round(value)} %"

  defp signed(value) do
    text =
      abs(value)
      |> Float.round(1)
      |> :erlang.float_to_binary(decimals: 1)
      |> String.replace(".", ",")

    if value < 0, do: "−" <> text, else: "+" <> text
  end
end
