defmodule ElixirLolCode.PickHelper.Reasons do
  @moduledoc """
  Functional Core: kurze deutsche Begründungen für die Vorschläge des Pick-Helfers – aus den
  Bestandteilen von `PickHelper.Pick` bzw. `PickHelper.Counter` plus den eigenen
  Lane-Werten im Matchup (`lane/4`). Keine IO.

  ## Pool-Vorschlag (`for_pick/3`, höchstens #{3} Sätze, wichtigster zuerst)

  1. **Matchup** (immer): eigene Bilanz gegen den Gegner und/oder Meta-Duell, ehrlich bei
     wenig Daten („nur 1 Spiel“, „nur Meta-Daten“, „keine Meta-Daten“).
     Gewicht = Abstand des Matchup-Werts von 50 %.
  2. **Comfort**: ab ±#{1.0} Punkten Comfort „Comfort-Pick: 61 % in 30 Spielen auf der
     Mid-Lane.“ bzw. „läuft insgesamt schwächer“; unter #{3} Spielen mit dem Champion
     „Wenig Erfahrung“. Gewicht = |Comfort|.
  3. **Lane-Phase**: ab #{2} eigenen Spielen im Matchup mit Gold @15: ab ±#{250} Gold „stark“
     bzw. „schwierig“, sonst „ausgeglichen“. Gewicht = |Ø Gold| / 100.

  Sortiert nach Gewicht (bei Gleichstand in obiger Reihenfolge).

  ## Konter (`for_counter/2`)

  „Meta-Konter: 56 % aus 412 Spielen gegen Veigar – du hast ihn noch nie gespielt; lohnt
  sich zum Üben im Normal Game.“ (bzw. „erst 2-mal … gespielt“).
  """

  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.PickHelper.{Counter, Pick}

  @max_reasons 3
  @comfort_min 1.0
  @few_champion_games 3
  @thin_own_games 3
  @lane_min_games 2
  @lane_gold_clear 250

  @roles %{
    "TOP" => "auf der Top-Lane",
    "JUNGLE" => "im Dschungel",
    "MIDDLE" => "auf der Mid-Lane",
    "BOTTOM" => "auf der Bot-Lane",
    "UTILITY" => "als Support"
  }

  @typedoc """
  Eigene Lane-Werte im Matchup (du minus Gegner): Ø Gold @15 und Ø CS @10 (gerundet) mit
  der Zahl der Spiele, die den Wert haben; `nil` ohne Spiele.
  """
  @type lane :: %{
          gold_15: integer() | nil,
          gold_15_games: non_neg_integer(),
          cs_10: float() | nil,
          cs_10_games: non_neg_integer()
        }

  @type names :: %{optional(String.t()) => String.t()}

  @doc "Ab so vielen eigenen Spielen mit Gold @15 gibt es einen Lane-Satz."
  @spec lane_min_games() :: pos_integer()
  def lane_min_games, do: @lane_min_games

  @doc """
  Eigene Lane-Werte mit `champion` gegen `opponent` in `role` (`nil` = alle Rollen) aus den
  gespeicherten Diffs der `PlayerGame`s (ohne Remakes).
  """
  @spec lane([PlayerGame.t()], String.t(), String.t() | nil, String.t() | nil) :: lane()
  def lane(games, champion, opponent, role) do
    selected =
      Enum.filter(games, fn game ->
        not game.remake and (is_nil(role) or game.team_position == role) and
          same?(game.champion_name, champion) and same?(game.opponent_champion_name, opponent)
      end)

    {gold, gold_games} = average(selected, & &1.gold_diff_at_15)
    {cs, cs_games} = average(selected, & &1.cs_diff_at_10)

    %{
      gold_15: gold && round(gold),
      gold_15_games: gold_games,
      cs_10: cs && Float.round(cs, 1),
      cs_10_games: cs_games
    }
  end

  defp average(games, fun) do
    case games |> Enum.map(fun) |> Enum.filter(&is_number/1) do
      [] -> {nil, 0}
      values -> {Enum.sum(values) / length(values), length(values)}
    end
  end

  @doc "Begründung eines Pool-Vorschlags (1–3 Sätze, siehe Moduldoku)."
  @spec for_pick(Pick.t(), lane() | nil, names()) :: [String.t()]
  def for_pick(%Pick{} = pick, lane \\ nil, names \\ %{}) do
    [matchup_reason(pick, names), comfort_reason(pick, names), lane_reason(lane, pick, names)]
    |> Enum.reject(&is_nil/1)
    |> Enum.with_index()
    |> Enum.sort_by(fn {{weight, _text}, index} -> {-weight, index} end)
    |> Enum.map(fn {{_weight, text}, _index} -> text end)
    |> Enum.take(@max_reasons)
  end

  defp matchup_reason(pick, names) do
    opponent = name(names, pick.opponent)
    champion = name(names, pick.champion)
    weight = if pick.matchup.value, do: abs(pick.matchup.value - 50.0), else: 0.0

    text =
      cond do
        pick.own_games > 0 and pick.meta_win_rate ->
          if pick.own_games < @thin_own_games,
            do:
              "Deine Bilanz gegen #{opponent}: #{record(pick)} (nur #{games_text(pick.own_games)}) " <>
                "– zählt kaum, vor allem Meta #{pct(pick.meta_win_rate)} #{meta_games_text(pick)}.",
            else:
              "Deine Bilanz gegen #{opponent}: #{record(pick)} (#{pct(own_rate(pick))}) " <>
                "– plus Meta #{pct(pick.meta_win_rate)} #{meta_games_text(pick)}."

        pick.own_games > 0 ->
          if pick.own_games < @thin_own_games,
            do:
              "Deine Bilanz gegen #{opponent}: #{record(pick)} (nur #{games_text(pick.own_games)}) " <>
                "– keine Meta-Daten zum Duell, wenig belastbar.",
            else:
              "Deine Bilanz gegen #{opponent}: #{record(pick)} (#{pct(own_rate(pick))}) " <>
                "– nur eigene Spiele, keine Meta-Daten zum Duell."

        pick.meta_win_rate ->
          "Nur Meta-Daten: #{champion} gewinnt #{pct(pick.meta_win_rate)} gegen #{opponent} " <>
            "#{meta_games_text(pick)} – du hast das Duell noch nie gespielt."

        true ->
          "Keine Daten zum Duell gegen #{opponent} – Rang nur aus deiner Stärke mit #{champion}."
      end

    {weight, text}
  end

  defp comfort_reason(%Pick{champion_games: 0}, _names), do: nil

  defp comfort_reason(pick, names) do
    champion = name(names, pick.champion)
    role = role_phrase(pick.role)
    rate = pct(pick.champion_wins * 100 / pick.champion_games)
    played = games_dative(pick.champion_games)

    cond do
      pick.champion_games < @few_champion_games ->
        {1.0,
         "Wenig Erfahrung: erst #{games_text(pick.champion_games)} mit #{champion}#{space(role)}."}

      pick.comfort >= @comfort_min ->
        {pick.comfort, "Comfort-Pick: #{rate} in #{played}#{space(role)}."}

      pick.comfort <= -@comfort_min ->
        baseline = if pick.baseline, do: " (dein Schnitt #{pct(pick.baseline)})", else: ""

        {-pick.comfort,
         "Mit #{champion} läuft es insgesamt schwächer: #{rate} in #{played}#{space(role)}#{baseline}."}

      true ->
        nil
    end
  end

  defp lane_reason(%{gold_15: gold, gold_15_games: n} = lane, pick, names)
       when is_number(gold) and n >= @lane_min_games do
    values =
      if is_number(lane.cs_10) and lane.cs_10_games >= @lane_min_games,
        do: "Ø #{signed(gold)} Gold @15, #{signed_decimal(lane.cs_10)} CS @10",
        else: "Ø #{signed(gold)} Gold @15"

    tail = "#{values} gegen #{name(names, pick.opponent)} (#{games_text(n)})."

    text =
      cond do
        gold >= @lane_gold_clear -> "In der Lane-Phase stark: " <> tail
        gold <= -@lane_gold_clear -> "Lane-Phase schwierig: " <> tail
        true -> "Lane-Phase ausgeglichen: " <> tail
      end

    {abs(gold) / 100, text}
  end

  defp lane_reason(_lane, _pick, _names), do: nil

  @doc "Begründung eines Meta-Konters (siehe Moduldoku)."
  @spec for_counter(Counter.t(), names()) :: [String.t()]
  def for_counter(%Counter{} = counter, names \\ %{}) do
    meta =
      "Meta-Konter: #{pct(counter.meta_win_rate)} aus #{int(counter.meta_games)} Spielen " <>
        "gegen #{name(names, counter.opponent)}"

    own =
      case counter.own_games do
        0 ->
          " – du hast ihn noch nie gespielt; lohnt sich zum Üben im Normal Game."

        n ->
          losses = n - counter.own_wins

          " – du hast ihn erst #{n}-mal#{space(role_phrase(counter.role))} gespielt " <>
            "(#{counter.own_wins}/#{losses}); erst im Normal Game üben."
      end

    [meta <> own]
  end

  @doc "Rolle als Ortsangabe („auf der Mid-Lane“, „als Support“), `nil` unbekannt."
  @spec role_phrase(String.t() | nil) :: String.t() | nil
  def role_phrase(role), do: Map.get(@roles, role)

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  defp record(pick), do: "#{pick.own_wins}/#{pick.own_games - pick.own_wins}"

  defp own_rate(pick), do: pick.own_wins * 100 / pick.own_games

  defp meta_games_text(%Pick{meta_source: %{low_sample?: true}, meta_games: n}),
    do: "aus nur #{int(n)} Spielen"

  defp meta_games_text(%Pick{meta_games: n}), do: "aus #{int(n)} Spielen"

  # Nominativ/Akkusativ („3 Spiele“) bzw. Dativ („in 3 Spielen“).
  defp games_text(1), do: "1 Spiel"
  defp games_text(n), do: "#{int(n)} Spiele"

  defp games_dative(1), do: "1 Spiel"
  defp games_dative(n), do: "#{int(n)} Spielen"

  defp space(nil), do: ""
  defp space(text), do: " " <> text

  defp pct(value), do: "#{round(value)} %"

  defp signed(value) when value > 0, do: "+#{int(value)}"
  defp signed(value) when value < 0, do: "−#{int(-value)}"
  defp signed(_value), do: "±0"

  defp signed_decimal(value) do
    text =
      value
      |> abs()
      |> Kernel.*(1.0)
      |> :erlang.float_to_binary(decimals: 1)
      |> String.replace(".", ",")
      |> String.replace_suffix(",0", "")

    cond do
      value > 0 -> "+" <> text
      value < 0 -> "−" <> text
      true -> "±0"
    end
  end

  defp int(value) do
    value
    |> round()
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1.")
    |> String.reverse()
  end

  defp name(names, id), do: Map.get(names, id, id)

  defp same?(a, b) when is_binary(a) and is_binary(b),
    do: String.downcase(a) == String.downcase(b)

  defp same?(_a, _b), do: false
end
