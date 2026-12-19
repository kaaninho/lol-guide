defmodule ElixirLolCode.Matchups.Core do
  @moduledoc """
  Functional Core der Matchup-Karte im Live-Spiel („Dein Matchup: X vs. Y“). Nur reine
  Funktionen.

  Eingabe sind bereits geladene Daten des Spielers: gespeicherte `PlayerGame`s, abgeleitete
  `LaneDetails.LaneGame`s und `Builds.PlayerBuild`s sowie die statischen Kataloge
  (Items/Runen/Zauber aus `StaticData.Core`) und Champion-Anzeigenamen. Die Lane- und
  Build-Auswertung wird nicht neu erfunden, sondern über `LaneDetails.Core.analyze/2` und
  `Builds.Core.analysis/3` wiederverwendet.

  ## Basis (`scope`)

  Champion-IDs werden ohne Groß-/Kleinschreibung verglichen (Riot schreibt z. B.
  "FiddleSticks", Data Dragon "Fiddlesticks"). Lane-, Todes-, Build-Werte und Tipps beziehen
  sich auf das Matchup, wenn es mindestens ein Spiel gibt; sonst auf den eigenen Champion
  gegen alle Gegner (Fallback); ohne Spiele mit dem Champion gibt es keine (`:none`).
  Unter `@min_games` Spielen im Matchup ist die Stichprobe `:small`.

  ## Meta (`put_meta/2`)

  Mit Meta-Daten des Duells (`Meta.MatchupView`, Silber/Gold) bekommt die Karte `meta`:
  die Meta-Werte, die mit `Meta.Blend.Core` gemischten Werte (eigene Bilanz bzw. eigene
  Ø-Diffs @10/@15 – nur wenn die Basis das Matchup selbst ist) und höchstens einen Tipp:

  - ab `@min_games` eigenen Spielen und ≥ #{10} Punkten Abstand: „Die Meta gewinnt, du
    verlierst“ (Meta ≥ 50 %) bzw. „Du gewinnst, obwohl die Meta verliert“ (Meta ≤ 50 %);
  - sonst (wenig eigene Spiele) bei belastbarer Meta: schweres (≤ 47 %) bzw. gutes
    (≥ 53 %) Matchup laut Meta.
  """

  alias ElixirLolCode.Builds.Core, as: BuildsCore
  alias ElixirLolCode.Builds.PlayerBuild
  alias ElixirLolCode.Champions.Core, as: ChampionsCore
  alias ElixirLolCode.LaneDetails.Core, as: LaneCore
  alias ElixirLolCode.LaneDetails.LaneGame
  alias ElixirLolCode.LiveGame.{Game, Record}
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Matchups.{Card, Opponent}
  alias ElixirLolCode.Meta.Blend.Core, as: Blend
  alias ElixirLolCode.Meta.MatchupView

  @min_games 5
  @top_rows 2
  @top_minutes 3
  @max_tips 3
  @meta_gap 10.0
  @meta_hard 47.0
  @meta_good 53.0

  @type input :: %{
          required(:champion) => String.t(),
          required(:opponent) => String.t(),
          optional(:games) => [PlayerGame.t()],
          optional(:lane_games) => [LaneGame.t()],
          optional(:builds) => [PlayerBuild.t()],
          optional(:items) => map(),
          optional(:runes) => map(),
          optional(:spells) => map(),
          optional(:champion_names) => ChampionsCore.names(),
          optional(:min_games) => pos_integer()
        }

  # --- Gegner-Auswahl ----------------------------------------------------------

  @doc """
  Auswählbare Gegner-Champions eines Live-Spiels in Spielreihenfolge (ohne unbekannte
  Champions, jeder Champion einmal). Ohne eigenen Spieler im Spiel → `[]`.
  """
  @spec opponents(Game.t()) :: [Opponent.t()]
  def opponents(%Game{enemy_matchups: matchups}) do
    for %{enemy: enemy} = m <- matchups,
        is_binary(enemy.champion_id) do
      %Opponent{
        champion_id: enemy.champion_id,
        champion_name: enemy.champion_name,
        likely?: m.likely_lane_opponent? == true
      }
    end
    |> Enum.uniq_by(& &1.champion_id)
  end

  @doc "Champion-ID des per Heuristik bestimmten Lane-Gegners oder `nil`."
  @spec default_opponent([Opponent.t()]) :: String.t() | nil
  def default_opponent(opponents) do
    case Enum.find(opponents, & &1.likely?) do
      %Opponent{champion_id: id} -> id
      nil -> nil
    end
  end

  @doc """
  Prüft eine Auswahl (z. B. aus einem Klick): nur Champion-IDs aus `opponents` sind
  erlaubt, sonst `nil`.
  """
  @spec select_opponent([Opponent.t()], term()) :: String.t() | nil
  def select_opponent(opponents, champion_id) when is_binary(champion_id) do
    if Enum.any?(opponents, &(&1.champion_id == champion_id)), do: champion_id
  end

  def select_opponent(_opponents, _champion_id), do: nil

  # --- Karte -----------------------------------------------------------------------

  @doc "Baut die Matchup-Karte (siehe `Matchups.Card` und Moduldoc)."
  @spec card(input()) :: Card.t()
  def card(%{champion: champion, opponent: opponent} = input)
      when is_binary(champion) and is_binary(opponent) do
    names = Map.get(input, :champion_names, %{})
    min_games = Map.get(input, :min_games, @min_games)
    games = input |> Map.get(:games, []) |> Enum.reject(&(&1.remake == true))

    mine = Enum.filter(games, &same?(&1.champion_name, champion))
    matchup = Enum.filter(mine, &same?(&1.opponent_champion_name, opponent))
    vs_opponent = Enum.filter(games, &same?(&1.opponent_champion_name, opponent))

    {scope, scope_games, scope_opponent} =
      cond do
        matchup != [] -> {:matchup, matchup, opponent}
        mine != [] -> {:champion, mine, nil}
        true -> {:none, [], nil}
      end

    base = %Card{
      champion: champion,
      opponent: opponent,
      champion_label: ChampionsCore.display_name(names, champion),
      opponent_label: ChampionsCore.display_name(names, opponent),
      record: to_record(matchup),
      champion_record: to_record(mine),
      opponent_record: to_record(vs_opponent),
      sample: sample(length(matchup), min_games),
      min_games: min_games,
      scope: scope,
      scope_games: length(scope_games)
    }

    if scope == :none do
      base
    else
      lane_games =
        input
        |> Map.get(:lane_games, [])
        |> select(champion, scope_opponent)

      analysis =
        LaneCore.analyze(lane_games,
          champion: champion,
          opponent: scope_opponent,
          champion_names: names
        )

      %Card{
        base
        | lane: lane_diffs(scope_games),
          deaths: deaths(scope_games, analysis),
          build: build(input, champion, scope_opponent),
          tips: Enum.take(analysis.tips, @max_tips)
      }
    end
  end

  @doc """
  Hängt Meta-Werte an die Karte (siehe Moduldoc). `nil` → Karte unverändert.

  `meta` = `%{view: MatchupView, win_rate: Blended, gold: %{at_10, at_15}, cs: %{at_10,
  at_15}, tip: String | nil}` (Blended = `Meta.Blended`).
  """
  @spec put_meta(Card.t(), MatchupView.t() | nil) :: Card.t()
  def put_meta(%Card{} = card, nil), do: card

  def put_meta(%Card{} = card, %MatchupView{} = view) do
    own_lane = if card.scope == :matchup, do: card.lane, else: nil
    lane_games = if own_lane, do: own_lane.games, else: 0

    blend_diff = fn metric, at ->
      own = own_lane && own_lane[metric][at]
      meta_games = view.timeline_games[at]
      Blend.mean(own, lane_games, view |> Map.fetch!(metric) |> Map.fetch!(at), meta_games)
    end

    meta = %{
      view: view,
      win_rate: Blend.win_rate(card.record.wins, card.record.games, view.win_rate, view.games),
      gold: %{at_10: blend_diff.(:gold, :at_10), at_15: blend_diff.(:gold, :at_15)},
      cs: %{at_10: blend_diff.(:cs, :at_10), at_15: blend_diff.(:cs, :at_15)},
      tip: meta_tip(card, view)
    }

    %{card | meta: meta}
  end

  defp meta_tip(_card, %MatchupView{win_rate: nil}), do: nil

  defp meta_tip(%Card{record: record} = card, view) do
    meta = view.win_rate
    own = record.win_rate
    solid_meta? = not view.source.low_sample?

    cond do
      record.games >= card.min_games and own - meta <= -@meta_gap and meta >= 50 ->
        "Die Meta gewinnt dieses Matchup (#{fmt(meta)} %), du nur #{fmt(own)} % in " <>
          "#{record.games} Spielen – vergleiche deine Builds und Runen mit den Meta-Builds."

      record.games >= card.min_games and own - meta >= @meta_gap and meta <= 50 ->
        "Du gewinnst dieses Matchup (#{fmt(own)} %), obwohl die Meta es verliert " <>
          "(#{fmt(meta)} %) – deine Spielweise funktioniert hier, bleib dabei."

      record.games < card.min_games and solid_meta? and meta <= @meta_hard ->
        "Laut Meta ein schweres Matchup (#{fmt(meta)} %) – spiel die Lane-Phase sicher."

      record.games < card.min_games and solid_meta? and meta >= @meta_good ->
        "Laut Meta ein gutes Matchup (#{fmt(meta)} %) – nutze den Vorteil früh."

      true ->
        nil
    end
  end

  defp fmt(value), do: value |> Float.round(1) |> Float.to_string() |> String.replace(".", ",")

  # Lane-Games/Builds des eigenen Champions (optional gegen `opponent`), Namen auf die
  # Data-Dragon-IDs normalisiert, damit die wiederverwendeten Cores exakt filtern können.
  defp select(records, champion, opponent) do
    for record <- records,
        same?(record.champion_name, champion),
        is_nil(opponent) or same?(record.opponent_champion_name, opponent) do
      %{
        record
        | champion_name: champion,
          opponent_champion_name: opponent || record.opponent_champion_name
      }
    end
  end

  defp sample(0, _min_games), do: :none
  defp sample(games, min_games) when games < min_games, do: :small
  defp sample(_games, _min_games), do: :solid

  defp lane_diffs(games) do
    %{
      gold: %{at_10: avg(games, :gold_diff_at_10), at_15: avg(games, :gold_diff_at_15)},
      cs: %{at_10: avg(games, :cs_diff_at_10), at_15: avg(games, :cs_diff_at_15)},
      xp: %{at_10: avg(games, :xp_diff_at_10), at_15: avg(games, :xp_diff_at_15)},
      games:
        Enum.count(games, &(is_integer(&1.gold_diff_at_10) or is_integer(&1.gold_diff_at_15)))
    }
  end

  defp deaths(games, analysis) do
    top_minutes =
      analysis.deaths_by_minute
      |> Enum.filter(&(&1.deaths > 0))
      |> Enum.sort_by(&{-&1.deaths, &1.minute})
      |> Enum.take(@top_minutes)
      |> Enum.sort_by(& &1.minute)

    %{
      avg_before_15: avg(games, :deaths_before_15) || analysis.avg_deaths,
      top_minutes: top_minutes,
      gank_share: analysis.gank_share,
      deaths_total: analysis.deaths_total,
      lane_games: analysis.games
    }
  end

  defp build(input, champion, opponent) do
    builds = input |> Map.get(:builds, []) |> select(champion, opponent)

    analysis =
      BuildsCore.analysis(builds, champion,
        opponent: opponent,
        items: Map.get(input, :items, %{}),
        runes: Map.get(input, :runes, %{}),
        spells: Map.get(input, :spells, %{})
      )

    %{
      keystones: Enum.take(analysis.keystones, @top_rows),
      summoner_spells: Enum.take(analysis.summoner_spells, @top_rows),
      first_items: Enum.take(analysis.first_items, @top_rows),
      item_cores: Enum.take(analysis.item_cores, @top_rows),
      games: analysis.games
    }
  end

  defp to_record(games) do
    wins = Enum.count(games, &(&1.win == true))
    total = length(games)
    diffs = for %{gold_diff_at_15: diff} <- games, is_integer(diff), do: diff

    %Record{
      games: total,
      wins: wins,
      losses: total - wins,
      win_rate: if(total == 0, do: 0.0, else: Float.round(wins * 100 / total, 1)),
      avg_gold_diff_at_15: if(diffs == [], do: nil, else: round(Enum.sum(diffs) / length(diffs))),
      gold_diff_games: length(diffs)
    }
  end

  defp avg(games, key) do
    case for(game <- games, value = Map.get(game, key), is_number(value), do: value) do
      [] -> nil
      values -> Float.round(Enum.sum(values) / length(values), 1)
    end
  end

  defp same?(a, b) when is_binary(a) and is_binary(b),
    do: String.downcase(a) == String.downcase(b)

  defp same?(_a, _b), do: false
end
