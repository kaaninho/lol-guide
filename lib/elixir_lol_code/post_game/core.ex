defmodule ElixirLolCode.PostGame.Core do
  @moduledoc """
  Functional Core der Spielauswertung („Post-Game-Review“): aus EINEM gespeicherten Spiel
  (`Matches.PlayerGame`), der Lane-Phase dieses Spiels (`LaneDetails.LaneGame`, optional),
  der eigenen Historie und den Meta-Werten (Silber/Gold) eine `PostGame.Review` bauen.
  Rein: alles kommt als Argument, kein IO.

  ## Vergleichswerte (Fallback-Kaskade)

  Je Vergleichszeile wird der genaueste Vergleich genommen, für den es genug Daten gibt:

  | Zeile | 1. | 2. | 3. |
  |---|---|---|---|
  | Gold-/CS-/XP-Vorsprung bei 10/15 Min. | Meta-Matchup (Champion + Rolle gegen diesen Lane-Gegner, ≥ 20 Spiele mit Timeline bis zu dieser Minute) | eigene Spiele mit dem Champion gegen diesen Gegner (≥ 3) | eigene Spiele mit dem Champion in der Rolle (≥ 5) |
  | KDA | Meta-Champion (Champion + Rolle gegen alle, nicht `low_sample?`) | eigene Spiele mit dem Champion (≥ 5) | – |
  | CS bei 10/15 Min., Tode vor Min. 15 | eigene Spiele mit dem Champion (≥ 5) | – | – |

  Die Meta kennt keine Lane-Diffs für „Champion gegen alle“ (nur je Duell) und keine
  absoluten CS-Werte – deshalb fehlen diese Stufen dort. Eigene Spiele = frühere Spiele
  (älter als das ausgewertete, ohne Remakes), die letzten 20 mit Wert.

  ## Bewertung und Hinweise

  Abweichung in die gute bzw. schlechte Richtung ab der Schwelle des Werts
  (`thresholds/0`) → `:good` bzw. `:bad`; `score` = Abweichung / Schwelle. Hinweise:
  `:bad`-Zeilen und Build-Abweichungen (Kern 1,2, Rune 1,0) nach `score`,
  höchstens 3; sind es weniger als 3, kommt die stärkste `:good`-Zeile als Stärke dazu.
  Ohne Vergleichszeilen gibt es keine Hinweise (`thin?`). Remakes werden nicht ausgewertet.
  """

  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.Champions.Core, as: ChampionsCore
  alias ElixirLolCode.LaneDetails.LaneGame
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Meta.{BuildsView, ChampionView, MatchupView, Source}
  alias ElixirLolCode.PostGame.{Basis, BuildComparison, Comparison, Hint, Review}

  # Schwellen: ab dieser Abweichung vom Vergleichswert gilt ein Wert als gut/schlecht.
  # Gold/XP: ~ ein halber Kill + Vasallenwelle; CS: ~ eine halbe Welle (10 Min.) bzw. 8 CS.
  @thresholds %{
    gold_diff_10: 250,
    gold_diff_15: 400,
    cs_diff_10: 5,
    cs_diff_15: 8,
    xp_diff_10: 250,
    xp_diff_15: 400,
    cs_10: 8,
    cs_15: 12,
    deaths_before_15: 1.0,
    kda: 1.0
  }

  # Meta-Matchup: Mindestzahl Spiele mit Timeline bis zur Minute.
  @min_meta_timeline_games 20
  # Eigene Historie: Mindestzahl Spiele gegen denselben Gegner bzw. mit dem Champion.
  @min_own_matchup_games 3
  @min_own_games 5
  # Eigene Historie: höchstens so viele der letzten Spiele.
  @own_history_limit 20
  # Meta-Build: Mindestzahl Spiele der häufigsten Wahl.
  @min_meta_build_games 20
  @core_size 3
  # Priorität der Build-Hinweise (in Vielfachen einer Schwelle).
  @core_hint_score 1.2
  @keystone_hint_score 1.0
  @max_hints 3

  @lane_metrics [
    {:gold_diff_10, "Goldvorsprung bei 10 Min.", :gold_diff_at_10, :gold, :at_10},
    {:cs_diff_10, "CS-Vorsprung bei 10 Min.", :cs_diff_at_10, :cs, :at_10},
    {:xp_diff_10, "XP-Vorsprung bei 10 Min.", :xp_diff_at_10, :xp, :at_10},
    {:gold_diff_15, "Goldvorsprung bei 15 Min.", :gold_diff_at_15, :gold, :at_15},
    {:cs_diff_15, "CS-Vorsprung bei 15 Min.", :cs_diff_at_15, :cs, :at_15},
    {:xp_diff_15, "XP-Vorsprung bei 15 Min.", :xp_diff_at_15, :xp, :at_15}
  ]

  @type inputs :: %{
          optional(:history) => [PlayerGame.t()],
          optional(:lane_game) => LaneGame.t() | nil,
          optional(:lane_history) => [LaneGame.t()],
          optional(:meta_matchup) => MatchupView.t() | nil,
          optional(:meta_champion) => ChampionView.t() | nil,
          optional(:build) => PlayerBuild.t() | nil,
          optional(:meta_builds) => BuildsView.t() | nil,
          optional(:items) => map(),
          optional(:runes) => map(),
          optional(:names) => map(),
          optional(:fallback_version) => String.t()
        }

  @doc "Schwellen je Vergleichszeile (siehe Moduldoku)."
  @spec thresholds() :: %{atom() => number()}
  def thresholds, do: @thresholds

  @doc "Das jüngste Spiel ohne Remake (nach `ended_at`, sonst `started_at`) oder `nil`."
  @spec latest_game([PlayerGame.t()]) :: PlayerGame.t() | nil
  def latest_game(games) do
    games
    |> Enum.reject(&(&1.remake == true))
    |> Enum.max_by(&sort_key/1, &later_or_equal?/2, fn -> nil end)
  end

  @doc """
  Data-Dragon-Version zum Patch des Spiels (`"16.24"` → `"16.24.1"`), sonst `fallback`.
  """
  @spec version(PlayerGame.t(), String.t()) :: String.t()
  def version(%PlayerGame{patch: patch}, fallback) do
    with true <- is_binary(patch),
         [major, minor | _] <- String.split(patch, "."),
         {_, ""} <- Integer.parse(major),
         {_, ""} <- Integer.parse(minor) do
      "#{major}.#{minor}.1"
    else
      _ -> fallback
    end
  end

  @doc """
  Soll nach diesem Wechsel des Live-Zustands ein Sync angestoßen werden? Genau beim
  Übergang von `:in_game` zu einem anderen Zustand (Spiel vorbei).
  """
  @spec game_ended?(atom() | nil, atom() | nil) :: boolean()
  def game_ended?(:in_game, new_state), do: new_state != :in_game
  def game_ended?(_previous, _new_state), do: false

  @doc "Baut die Auswertung (siehe Moduldoku); `inputs` siehe `t:inputs/0`."
  @spec review(PlayerGame.t(), inputs()) :: Review.t()
  def review(%PlayerGame{} = game, inputs) do
    names = Map.get(inputs, :names, %{})
    head = head(game, names, Map.get(inputs, :fallback_version, "16.24.1"))

    if game.remake do
      %Review{head | status: :remake}
    else
      ctx = context(game, inputs, names)
      comparisons = comparisons(game, ctx)
      build = build_comparison(ctx)

      %Review{
        head
        | status: status(game, ctx.lane_game),
          comparisons: comparisons,
          build: build,
          hints: hints(comparisons, build, ctx),
          thin?: comparisons == []
      }
    end
  end

  @doc """
  Zahl als Text (deutsch): `decimals` Nachkommastellen, Tausenderpunkte, mit `signed: true`
  ein `+` vor positiven Werten.
  """
  @spec format(number() | nil, non_neg_integer(), keyword()) :: String.t()
  def format(value, decimals \\ 0, opts \\ [])
  def format(nil, _decimals, _opts), do: "–"

  def format(value, decimals, opts) do
    rounded = round_to(value, decimals)
    sign = if Keyword.get(opts, :signed, false) and rounded > 0, do: "+", else: ""
    text = if rounded < 0, do: "-" <> digits(-rounded, decimals), else: digits(rounded, decimals)
    sign <> text
  end

  # ---------------------------------------------------------------------------
  # Kopf
  # ---------------------------------------------------------------------------

  defp head(game, names, fallback_version) do
    opponent = blank_to_nil(game.opponent_champion_name)

    %Review{
      match_id: game.match_id,
      champion: game.champion_name,
      champion_name: ChampionsCore.display_name(names, game.champion_name),
      opponent: opponent,
      opponent_name: opponent && ChampionsCore.display_name(names, opponent),
      role: blank_to_nil(game.team_position),
      win: game.win == true,
      remake: game.remake == true,
      kills: game.kills || 0,
      deaths: game.deaths || 0,
      assists: game.assists || 0,
      cs: game.cs || 0,
      duration_seconds: game.duration_seconds,
      ended_at: game.ended_at || game.started_at,
      patch: game.patch,
      version: version(game, fallback_version)
    }
  end

  defp status(game, lane_game) do
    if is_nil(game.gold_diff_at_10) and is_nil(game.cs_diff_at_10) and is_nil(lane_game),
      do: :no_timeline,
      else: :ok
  end

  # ---------------------------------------------------------------------------
  # Kontext: eigene Historie, Namen, Meta
  # ---------------------------------------------------------------------------

  defp context(game, inputs, names) do
    own_champion =
      inputs
      |> Map.get(:history, [])
      |> Enum.filter(&comparable?(&1, game))
      |> Enum.sort_by(&sort_key/1, &later_or_equal?/2)

    opponent = blank_to_nil(game.opponent_champion_name)

    own_matchup =
      if opponent,
        do: Enum.filter(own_champion, &(&1.opponent_champion_name == opponent)),
        else: []

    lane_history =
      inputs
      |> Map.get(:lane_history, [])
      |> Enum.filter(&comparable?(&1, game))
      |> Enum.sort_by(&sort_key/1, &later_or_equal?/2)

    %{
      game: game,
      champion_name: ChampionsCore.display_name(names, game.champion_name),
      opponent_name: opponent && ChampionsCore.display_name(names, opponent),
      own_champion: own_champion,
      own_matchup: own_matchup,
      lane_game: Map.get(inputs, :lane_game),
      lane_history: lane_history,
      meta_matchup: Map.get(inputs, :meta_matchup),
      meta_champion: Map.get(inputs, :meta_champion),
      build: Map.get(inputs, :build),
      meta_builds: Map.get(inputs, :meta_builds),
      items: Map.get(inputs, :items, %{}),
      runes: Map.get(inputs, :runes, %{})
    }
  end

  # Frühere Spiele (bzw. Lane-Spiele) mit demselben Champion in derselben Rolle.
  defp comparable?(other, game) do
    other.match_id != game.match_id and Map.get(other, :remake) != true and
      other.champion_name == game.champion_name and
      (blank_to_nil(game.team_position) == nil or other.team_position == game.team_position) and
      older?(other, game)
  end

  defp older?(%{ended_at: %DateTime{} = a}, %{ended_at: %DateTime{} = b}),
    do: DateTime.compare(a, b) == :lt

  defp older?(_other, _game), do: true

  # ---------------------------------------------------------------------------
  # Vergleichszeilen
  # ---------------------------------------------------------------------------

  defp comparisons(game, ctx) do
    lane =
      for {key, label, field, metric, at} <- @lane_metrics,
          value = Map.get(game, field),
          not is_nil(value),
          {reference, basis} <- [lane_reference(ctx, field, metric, at)] do
        comparison(key, label, value, reference, basis, signed?: true)
      end

    lane ++ cs_rows(ctx) ++ deaths_row(game, ctx) ++ kda_row(game, ctx)
  end

  defp lane_reference(ctx, field, metric, at) do
    meta_lane_reference(ctx, metric, at) ||
      own_reference(ctx.own_matchup, field, @min_own_matchup_games, &own_matchup_basis(ctx, &1)) ||
      own_reference(ctx.own_champion, field, @min_own_games, &own_champion_basis(ctx, &1)) ||
      :none
  end

  defp meta_lane_reference(%{meta_matchup: %MatchupView{} = view} = ctx, metric, at) do
    games = Map.get(view.timeline_games, at, 0)
    value = view |> Map.get(metric) |> Map.get(at)

    if games >= @min_meta_timeline_games and is_number(value) do
      {value * 1.0,
       %Basis{
         kind: :meta_matchup,
         games: games,
         text: meta_text(view.source, games),
         subject:
           "Meta-Schnitt in diesem Matchup (#{ctx.champion_name} gegen #{ctx.opponent_name})"
       }}
    end
  end

  defp meta_lane_reference(_ctx, _metric, _at), do: nil

  defp own_reference(games, field, min_games, basis_fun) do
    values =
      games
      |> Enum.map(&Map.get(&1, field))
      |> Enum.reject(&is_nil/1)
      |> Enum.take(@own_history_limit)

    if length(values) >= min_games,
      do: {Enum.sum(values) / length(values), basis_fun.(length(values))}
  end

  defp own_matchup_basis(ctx, n) do
    %Basis{
      kind: :own_matchup,
      games: n,
      text: "deine letzten #{n} Spiele mit #{ctx.champion_name} gegen #{ctx.opponent_name}",
      subject: "Schnitt mit #{ctx.champion_name} gegen #{ctx.opponent_name}"
    }
  end

  defp own_champion_basis(ctx, n) do
    %Basis{
      kind: :own_champion,
      games: n,
      text: "deine letzten #{n} Spiele mit #{ctx.champion_name}",
      subject: "Schnitt mit #{ctx.champion_name}"
    }
  end

  # Absolute CS bei 10/15 Min. aus der Lane-Phase (nur eigene Historie).
  defp cs_rows(%{lane_game: %LaneGame{} = lane_game} = ctx) do
    for {key, label, minute} <- [{:cs_10, "CS bei 10 Min.", 10}, {:cs_15, "CS bei 15 Min.", 15}],
        value = minute_cs(lane_game, minute),
        not is_nil(value),
        {reference, basis} <- [lane_cs_reference(ctx, minute)] do
      comparison(key, label, value, reference, basis)
    end
  end

  defp cs_rows(_ctx), do: []

  defp lane_cs_reference(ctx, minute) do
    values =
      ctx.lane_history
      |> Enum.map(&minute_cs(&1, minute))
      |> Enum.reject(&is_nil/1)
      |> Enum.take(@own_history_limit)

    if length(values) >= @min_own_games,
      do: {Enum.sum(values) / length(values), own_champion_basis(ctx, length(values))},
      else: :none
  end

  defp minute_cs(%LaneGame{minutes: minutes}, minute) do
    Enum.find_value(minutes, fn
      %{minute: ^minute, cs: cs} -> cs
      _ -> nil
    end)
  end

  defp deaths_row(%PlayerGame{deaths_before_15: nil}, _ctx), do: []

  defp deaths_row(game, ctx) do
    case own_reference(
           ctx.own_champion,
           :deaths_before_15,
           @min_own_games,
           &own_champion_basis(ctx, &1)
         ) do
      {reference, basis} ->
        [
          comparison(
            :deaths_before_15,
            "Tode vor Min. 15",
            game.deaths_before_15,
            reference,
            basis,
            higher_better?: false,
            decimals: 1
          )
        ]

      nil ->
        []
    end
  end

  defp kda_row(game, ctx) do
    value = kda(game.kills, game.deaths, game.assists)

    reference =
      case ctx.meta_champion do
        %ChampionView{kda: kda, source: %Source{low_sample?: false} = source, games: games}
        when is_number(kda) ->
          {kda * 1.0,
           %Basis{
             kind: :meta_champion,
             games: games,
             text: meta_text(source, games),
             subject: "Meta-Schnitt von #{ctx.champion_name}"
           }}

        _ ->
          own_kda(ctx)
      end

    case reference do
      {ref, basis} -> [comparison(:kda, "KDA", value, ref, basis, decimals: 1)]
      nil -> []
    end
  end

  defp own_kda(ctx) do
    games = Enum.take(ctx.own_champion, @own_history_limit)

    if length(games) >= @min_own_games do
      sum = fn field -> games |> Enum.map(&(Map.get(&1, field) || 0)) |> Enum.sum() end

      {kda(sum.(:kills), sum.(:deaths), sum.(:assists)), own_champion_basis(ctx, length(games))}
    end
  end

  defp kda(kills, deaths, assists),
    do: Float.round(((kills || 0) + (assists || 0)) / max(deaths || 0, 1), 2)

  defp comparison(key, label, value, reference, basis, opts \\ []) do
    higher_better? = Keyword.get(opts, :higher_better?, true)
    threshold = Map.fetch!(@thresholds, key)
    delta = value - reference
    signed_delta = if higher_better?, do: delta, else: -delta

    verdict =
      cond do
        signed_delta >= threshold -> :good
        signed_delta <= -threshold -> :bad
        true -> :neutral
      end

    %Comparison{
      key: key,
      label: label,
      value: value,
      reference: reference * 1.0,
      delta: delta * 1.0,
      basis: basis,
      higher_better?: higher_better?,
      signed?: Keyword.get(opts, :signed?, false),
      verdict: verdict,
      score: Float.round(abs(signed_delta) / threshold, 2),
      decimals: Keyword.get(opts, :decimals, 0)
    }
  end

  # ---------------------------------------------------------------------------
  # Build-Vergleich
  # ---------------------------------------------------------------------------

  defp build_comparison(%{build: %PlayerBuild{} = build, meta_builds: %BuildsView{} = view} = ctx) do
    own_core = build |> BuildsCore.finished_items(ctx.items) |> Enum.take(@core_size)

    core =
      with [_ | _] <- own_core,
           {%{key: meta_key} = row, vs?} <-
             meta_choice(view, :core, &(length(&1.key) == @core_size)) do
        own_set = MapSet.new(own_core)
        meta_set = meta_key |> Enum.take(length(own_core)) |> MapSet.new()

        entry(row, vs?,
          own: own_core,
          own_label: items_label(own_core, ctx.items),
          meta_label: items_label(meta_key, ctx.items),
          matches?: own_set == meta_set
        )
      else
        _ -> nil
      end

    keystone =
      with id when is_integer(id) <- build.keystone,
           {%{key: meta_key} = row, vs?} <- meta_choice(view, :keystone, fn _ -> true end) do
        entry(row, vs?,
          own: id,
          own_label: catalog_name(ctx.runes, id, "Rune"),
          meta_label: catalog_name(ctx.runes, meta_key, "Rune"),
          matches?: id == meta_key
        )
      else
        _ -> nil
      end

    if core || keystone do
      %BuildComparison{
        core: core,
        keystone: keystone,
        source: meta_text(view.source, view.source.games)
      }
    end
  end

  defp build_comparison(_ctx), do: nil

  defp entry(row, vs?, fields) do
    fields
    |> Map.new()
    |> Map.merge(%{
      meta: row.key,
      games: row.games,
      win_rate: row.win_rate,
      share: row.share,
      vs_opponent?: vs?
    })
  end

  # Häufigste Meta-Wahl: gegen genau diesen Gegner, wenn es dort genug Spiele gibt, sonst gegen alle.
  defp meta_choice(view, kind, filter) do
    vs =
      case view do
        %BuildsView{opponent_source: %Source{low_sample?: false}, vs_opponent: %{^kind => rows}} ->
          top_row(rows, filter)

        _ ->
          nil
      end

    case vs do
      nil ->
        case top_row(Map.get(view.rows, kind, []), filter) do
          nil -> nil
          row -> {row, false}
        end

      row ->
        {row, true}
    end
  end

  defp top_row(rows, filter) do
    rows
    |> Enum.filter(&(filter.(&1) and &1.games >= @min_meta_build_games))
    |> Enum.max_by(& &1.games, fn -> nil end)
  end

  defp items_label(ids, items),
    do: Enum.map_join(ids, " → ", &catalog_name(items, &1, "Item"))

  defp catalog_name(catalog, id, kind) do
    case Map.get(catalog, id) do
      %{name: name} when is_binary(name) -> name
      _ -> "#{kind} #{id}"
    end
  end

  # ---------------------------------------------------------------------------
  # Hinweise
  # ---------------------------------------------------------------------------

  defp hints(comparisons, build, ctx) do
    improve =
      for %Comparison{verdict: :bad} = c <- comparisons do
        %Hint{kind: :improve, key: c.key, text: improve_text(c), score: c.score}
      end

    ranked =
      (improve ++ build_hints(build, ctx))
      |> Enum.sort_by(& &1.score, :desc)
      |> Enum.take(@max_hints)

    if length(ranked) < @max_hints do
      ranked ++ strength_hint(comparisons)
    else
      ranked
    end
  end

  defp strength_hint(comparisons) do
    comparisons
    |> Enum.filter(&(&1.verdict == :good))
    |> Enum.max_by(& &1.score, fn -> nil end)
    |> case do
      nil ->
        []

      c ->
        [
          %Hint{
            kind: :strength,
            key: c.key,
            score: c.score,
            text:
              "#{c.label}: #{value_text(c)} – #{if c.higher_better?, do: "stärker", else: "besser"} " <>
                "als #{with_article(c.basis, :nominative)} (#{reference_text(c)})."
          }
        ]
    end
  end

  defp improve_text(c) do
    direction = if c.delta < 0, do: "unter", else: "über"

    "#{c.label}: #{value_text(c)} – #{format(abs(c.delta), c.decimals)} #{direction} " <>
      "#{with_article(c.basis, :dative)} (#{reference_text(c)})."
  end

  # „dem Meta-Schnitt …“ / „deinem Schnitt …“ bzw. „der Meta-Schnitt …“ / „dein Schnitt …“
  defp with_article(%Basis{kind: kind, subject: subject}, :dative)
       when kind in [:own_matchup, :own_champion],
       do: "deinem " <> subject

  defp with_article(%Basis{subject: subject}, :dative), do: "dem " <> subject

  defp with_article(%Basis{kind: kind, subject: subject}, :nominative)
       when kind in [:own_matchup, :own_champion],
       do: "dein " <> subject

  defp with_article(%Basis{subject: subject}, :nominative), do: "der " <> subject

  defp value_text(c),
    do: format(c.value, if(is_float(c.value), do: c.decimals, else: 0), signed: c.signed?)

  defp reference_text(c), do: format(c.reference, c.decimals, signed: c.signed?)

  defp build_hints(nil, _ctx), do: []

  defp build_hints(%BuildComparison{core: core, keystone: keystone}, ctx) do
    cond do
      core && not core.matches? ->
        [
          %Hint{
            kind: :build,
            key: :core,
            score: @core_hint_score,
            text:
              "Dein Kern (#{core.own_label}) weicht vom häufigsten Meta-Kern#{vs_text(core, ctx)} ab " <>
                "(#{core.meta_label}, #{stats_text(core)})."
          }
        ]

      keystone && not keystone.matches? ->
        [
          %Hint{
            kind: :build,
            key: :keystone,
            score: @keystone_hint_score,
            text:
              "Deine Rune (#{keystone.own_label}) weicht von der häufigsten Meta-Wahl#{vs_text(keystone, ctx)} ab " <>
                "(#{keystone.meta_label}, #{stats_text(keystone)})."
          }
        ]

      true ->
        []
    end
  end

  defp vs_text(%{vs_opponent?: true}, %{opponent_name: name}) when is_binary(name),
    do: " gegen #{name}"

  defp vs_text(_entry, _ctx), do: ""

  defp stats_text(%{win_rate: rate, games: games}) when is_number(rate),
    do: "#{format(rate, 0)} % Winrate in #{format(games, 0)} Spielen"

  defp stats_text(%{games: games}), do: "#{format(games, 0)} Spiele"

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  defp meta_text(%Source{} = source, games) do
    tiers = source.tiers |> Enum.map(&tier_name/1) |> Enum.join("/")
    tiers = if tiers == "", do: "Silber/Gold", else: tiers
    patches = Enum.join(source.patches, " + ")

    "Meta #{tiers} · Patch #{patches} · #{format(games, 0)} Spiele"
  end

  defp tier_name("SILVER"), do: "Silber"
  defp tier_name("GOLD"), do: "Gold"
  defp tier_name(tier), do: tier |> to_string() |> String.capitalize()

  defp sort_key(%{ended_at: %DateTime{} = at}), do: at
  defp sort_key(%{started_at: %DateTime{} = at}), do: at
  defp sort_key(_game), do: ~U[1970-01-01 00:00:00Z]

  defp later_or_equal?(a, b), do: DateTime.compare(a, b) != :lt

  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value

  defp round_to(value, 0), do: round(value)
  defp round_to(value, decimals), do: Float.round(value * 1.0, decimals)

  defp digits(value, 0), do: value |> Integer.to_string() |> thousands()

  defp digits(value, decimals) do
    [int, frac] =
      value |> :erlang.float_to_binary(decimals: decimals) |> String.split(".")

    thousands(int) <> "," <> frac
  end

  defp thousands(int) when byte_size(int) <= 3, do: int

  defp thousands(int) do
    int
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join(".", &Enum.join/1)
    |> String.reverse()
  end
end
