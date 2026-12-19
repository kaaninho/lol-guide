defmodule ElixirLolCode.Goals.Core do
  @moduledoc """
  Functional Core der Trainingsziele (Shell: `ElixirLolCode.Goals`).

  - Zieltypen (`kinds/0`): Bezeichnung, Vergleich (≥/≤), Wertebereich, Standardwert und
    Datenquelle. Neue Typen: Eintrag in `@kinds` + Klausel in `measure/2`.
  - `facts/3`: Messwerte EINES Spiels aus `PlayerGame`, abgeleiteter Lane-Phase
    (`LaneDetails.LaneGame`, aus der Timeline) und Roh-Match (match-v5).
  - `evaluate/2`: ein Ziel gegen diese Messwerte → erfüllt/verfehlt/nicht messbar + Ist-Wert.
  - `considered_games/2`, `results/3`, `progress/2`: Spiele eines Ziels (ab Anlegen, optional
    rückwirkend 20 davor), Auswertung und Fortschritt (Quoten, Serien, Trend, Verlauf).
  - `new_goal/3`, `changes/2`: Formular-Validierung (deutsche Fehlertexte).

  Rein: keine Zeit, kein IO – `now` und alle Daten kommen als Argument.
  """

  alias ElixirLolCode.Goals.{Goal, Progress, Result}
  alias ElixirLolCode.LaneDetails.LaneGame
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.PostGame.Core, as: PostGameCore

  @typedoc "Datenquelle eines Zieltyps: Spiel (immer), Lane-Phase (Timeline) oder Roh-Match."
  @type source :: :game | :lane | :raw_match

  @type kind_spec :: %{
          kind: atom(),
          label: String.t(),
          op: :gte | :lte | :no_death_before,
          unit: String.t(),
          decimals: non_neg_integer(),
          min: number(),
          max: number(),
          default: number(),
          source: source(),
          data: String.t()
        }

  @kinds [
    %{
      kind: :cs_at_10,
      label: "CS @10",
      op: :gte,
      unit: "",
      decimals: 0,
      min: 0,
      max: 150,
      default: 70,
      source: :lane,
      data: "Timeline (Lane-Phase, Minute 10)"
    },
    %{
      kind: :cs_per_min,
      label: "CS/Min",
      op: :gte,
      unit: "",
      decimals: 1,
      min: 0,
      max: 15,
      default: 7,
      source: :game,
      data: "Spiel (CS ÷ Spielminuten)"
    },
    %{
      kind: :deaths,
      label: "Tode",
      op: :lte,
      unit: "",
      decimals: 0,
      min: 0,
      max: 30,
      default: 4,
      source: :game,
      data: "Spiel"
    },
    %{
      kind: :control_wards,
      label: "Kontrollwards gekauft",
      op: :gte,
      unit: "",
      decimals: 0,
      min: 0,
      max: 20,
      default: 2,
      source: :raw_match,
      data: "Roh-Match (visionWardsBoughtInGame)"
    },
    %{
      kind: :vision_per_min,
      label: "Vision Score/Min",
      op: :gte,
      unit: "",
      decimals: 2,
      min: 0,
      max: 5,
      default: 1,
      source: :game,
      data: "Spiel (Vision Score ÷ Spielminuten)"
    },
    %{
      kind: :gold_diff_at_15,
      label: "Goldvorsprung @15",
      op: :gte,
      unit: "",
      decimals: 0,
      min: -5000,
      max: 5000,
      default: 0,
      source: :game,
      data: "Timeline (Gold-Diff zum Lane-Gegner @15)"
    },
    %{
      kind: :kill_participation,
      label: "Kill-Beteiligung",
      op: :gte,
      unit: " %",
      decimals: 0,
      min: 0,
      max: 100,
      default: 50,
      source: :game,
      data: "Spiel"
    },
    %{
      kind: :no_death_before,
      label: "Kein Tod vor Min.",
      op: :no_death_before,
      unit: "",
      decimals: 0,
      min: 1,
      max: 15,
      default: 10,
      source: :lane,
      data: "Timeline (Tode vor 15:00)"
    }
  ]

  @kind_names Enum.map(@kinds, & &1.kind)

  @roles [
    {"TOP", "Top"},
    {"JUNGLE", "Jungle"},
    {"MIDDLE", "Mid"},
    {"BOTTOM", "Bot"},
    {"UTILITY", "Support"}
  ]

  @retroactive_games 20
  @window 100
  @strip 20
  @trend_window 10
  @trend_min 5
  @trend_points 10
  @rolling 5

  # ---------------------------------------------------------------------------
  # Zieltypen
  # ---------------------------------------------------------------------------

  @doc "Alle Zieltypen in Anzeigereihenfolge."
  @spec kinds() :: [kind_spec()]
  def kinds, do: @kinds

  @doc "Spezifikation eines Zieltyps (`nil` für unbekannte)."
  @spec kind(atom()) :: kind_spec() | nil
  def kind(kind), do: Enum.find(@kinds, &(&1.kind == kind))

  @doc "Zieltyp aus Text (Formular, Datenbank); unbekannte → `nil`."
  @spec parse_kind(String.t() | atom() | nil) :: atom() | nil
  def parse_kind(kind) when kind in @kind_names, do: kind

  def parse_kind(text) when is_binary(text),
    do: Enum.find(@kind_names, &(Atom.to_string(&1) == text))

  def parse_kind(_other), do: nil

  @doc "Rollen `{wert, anzeige}` für die Einschränkung."
  @spec roles() :: [{String.t(), String.t()}]
  def roles, do: @roles

  @doc "Anzeigename einer Rolle (`nil` bleibt `nil`)."
  @spec role_label(String.t() | nil) :: String.t() | nil
  def role_label(nil), do: nil
  def role_label(role), do: Enum.find_value(@roles, role, fn {r, l} -> r == role && l end)

  @doc "Welche Datenquellen brauchen diese Ziele? (`:game` ist immer da.)"
  @spec sources([Goal.t()]) :: MapSet.t(source())
  def sources(goals) do
    goals
    |> Enum.map(&kind(&1.kind))
    |> Enum.reject(&is_nil/1)
    |> MapSet.new(& &1.source)
  end

  # ---------------------------------------------------------------------------
  # Messwerte eines Spiels
  # ---------------------------------------------------------------------------

  @typedoc "Messwerte eines Spiels; `nil` = nicht vorhanden."
  @type facts :: %{
          cs_at_10: number() | nil,
          cs_per_min: float() | nil,
          deaths: non_neg_integer() | nil,
          control_wards: non_neg_integer() | nil,
          vision_per_min: float() | nil,
          gold_diff_at_15: integer() | nil,
          kill_participation: float() | nil,
          first_death_ms: non_neg_integer() | :none | nil,
          duration_seconds: non_neg_integer()
        }

  @doc """
  Messwerte eines Spiels. `lane_game`: abgeleitete Lane-Phase (Timeline, `nil` ohne Timeline
  oder Lane-Gegner), `raw_match`: gespeichertes match-v5-JSON (`nil` ohne).
  """
  @spec facts(PlayerGame.t(), LaneGame.t() | nil, map() | nil) :: facts()
  def facts(%PlayerGame{} = game, lane_game, raw_match) do
    minutes = per_minute_divisor(game.duration_seconds)

    %{
      cs_at_10: lane_minute(lane_game, 10, :cs),
      cs_per_min: minutes && (game.cs || 0) / minutes,
      deaths: game.deaths,
      control_wards: control_wards(raw_match, game.puuid),
      vision_per_min: minutes && (game.vision_score || 0) / minutes,
      gold_diff_at_15: game.gold_diff_at_15 || lane_minute(lane_game, 15, :gold_diff),
      kill_participation: game.kill_participation && game.kill_participation * 100,
      first_death_ms: first_death(lane_game),
      duration_seconds: game.duration_seconds || 0
    }
  end

  defp per_minute_divisor(seconds) when is_integer(seconds) and seconds > 0, do: seconds / 60
  defp per_minute_divisor(_seconds), do: nil

  defp lane_minute(%LaneGame{minutes: minutes}, minute, key) do
    Enum.find_value(minutes, fn m -> m.minute == minute && Map.get(m, key) end)
  end

  defp lane_minute(_lane_game, _minute, _key), do: nil

  defp first_death(%LaneGame{deaths: []}), do: :none
  defp first_death(%LaneGame{deaths: deaths}), do: deaths |> Enum.map(& &1.at_ms) |> Enum.min()
  defp first_death(_lane_game), do: nil

  defp control_wards(%{"info" => %{"participants" => participants}}, puuid)
       when is_list(participants) do
    Enum.find_value(participants, fn
      %{"puuid" => ^puuid, "visionWardsBoughtInGame" => n} when is_integer(n) -> n
      _ -> nil
    end)
  end

  defp control_wards(_raw_match, _puuid), do: nil

  # ---------------------------------------------------------------------------
  # Auswertung
  # ---------------------------------------------------------------------------

  @doc "Ein Ziel gegen die Messwerte eines Spiels → `{status, ist_wert}`."
  @spec evaluate(Goal.t(), facts()) :: {Result.status(), number() | :none | nil}
  def evaluate(%Goal{kind: :no_death_before, target: target}, facts) do
    limit_ms = round(target * 60_000)
    too_short? = Map.get(facts, :duration_seconds, 0) * 1000 < limit_ms

    case facts.first_death_ms do
      nil -> {:unmeasurable, nil}
      :none when too_short? -> {:unmeasurable, :none}
      :none -> {:met, :none}
      at_ms when at_ms >= limit_ms -> {:met, at_ms}
      at_ms -> {:missed, at_ms}
    end
  end

  def evaluate(%Goal{kind: kind, target: target}, facts) do
    case {kind(kind), Map.get(facts, kind)} do
      {nil, _value} ->
        {:unmeasurable, nil}

      {_spec, nil} ->
        {:unmeasurable, nil}

      {spec, value} ->
        value = round_value(value, spec.decimals)
        {if(compare(spec.op, value, target), do: :met, else: :missed), value}
    end
  end

  defp compare(:gte, value, target), do: value >= target
  defp compare(:lte, value, target), do: value <= target

  defp round_value(value, 0), do: round(value)
  defp round_value(value, decimals), do: Float.round(value * 1.0, decimals)

  @doc "Gilt das Ziel für dieses Spiel? (kein Remake, Champion/Rolle passen.)"
  @spec applies?(Goal.t(), PlayerGame.t()) :: boolean()
  def applies?(%Goal{} = goal, %PlayerGame{} = game) do
    game.remake != true and
      (goal.champion_name in [nil, ""] or goal.champion_name == game.champion_name) and
      (goal.role in [nil, ""] or goal.role == game.team_position)
  end

  @doc """
  Die Spiele eines Ziels (Eingabe: Spiele neueste zuerst): passende Spiele ab `created_at`,
  bei `retroactive` zusätzlich die letzten #{@retroactive_games} passenden davor; insgesamt
  höchstens #{@window}. Ergebnis `{spiel, vor_dem_ziel?}`, neueste zuerst.
  """
  @spec considered_games(Goal.t(), [PlayerGame.t()]) :: [{PlayerGame.t(), boolean()}]
  def considered_games(%Goal{} = goal, games) do
    {after_games, before_games} =
      games
      |> Enum.filter(&applies?(goal, &1))
      |> Enum.split_with(&since_goal?(goal, &1))

    before =
      if goal.retroactive, do: Enum.take(before_games, @retroactive_games), else: []

    (Enum.map(after_games, &{&1, false}) ++ Enum.map(before, &{&1, true}))
    |> Enum.take(@window)
  end

  defp since_goal?(%Goal{created_at: nil}, _game), do: true
  defp since_goal?(_goal, %PlayerGame{ended_at: nil}), do: false

  defp since_goal?(%Goal{created_at: created_at}, %PlayerGame{ended_at: ended_at}),
    do: DateTime.compare(ended_at, created_at) != :lt

  @doc """
  Ergebnisse eines Ziels über die betrachteten Spiele. `facts_by_match`: `match_id → facts`
  (fehlende Spiele werden nur mit dem `PlayerGame` gemessen).
  """
  @spec results(Goal.t(), [{PlayerGame.t(), boolean()}], %{String.t() => facts()}) ::
          [Result.t()]
  def results(%Goal{} = goal, considered, facts_by_match) do
    Enum.map(considered, fn {game, before?} ->
      facts = Map.get_lazy(facts_by_match, game.match_id, fn -> facts(game, nil, nil) end)
      result(goal, game, facts, before?)
    end)
  end

  @doc "Ein Spiel gegen ein Ziel (für die Spielauswertung)."
  @spec result(Goal.t(), PlayerGame.t(), facts(), boolean()) :: Result.t()
  def result(%Goal{} = goal, %PlayerGame{} = game, facts, before? \\ false) do
    {status, value} = evaluate(goal, facts)

    %Result{
      match_id: game.match_id,
      status: status,
      value: value,
      ended_at: game.ended_at,
      champion_name: game.champion_name,
      before_goal?: before?
    }
  end

  @doc "Fortschritt aus den Ergebnissen (neueste zuerst)."
  @spec progress(Goal.t(), [Result.t()]) :: Progress.t()
  def progress(%Goal{} = goal, results) do
    measured = Enum.reject(results, &(&1.status == :unmeasurable))
    chronological = Enum.reverse(measured)

    %Progress{
      goal: goal,
      results: results,
      strip: results |> Enum.take(@strip) |> Enum.reverse(),
      rate_10: rate(Enum.take(results, 10)),
      rate_20: rate(Enum.take(results, 20)),
      current_streak: measured |> Enum.take_while(&(&1.status == :met)) |> length(),
      best_streak: best_streak(chronological),
      trend: trend(measured),
      history: history(chronological),
      baseline: baseline(goal, results)
    }
  end

  @doc "Quote `%{met, measured, rate}` (nicht messbare zählen nicht mit)."
  @spec rate([Result.t()]) :: Progress.rate()
  def rate(results) do
    met = Enum.count(results, &(&1.status == :met))
    measured = Enum.count(results, &(&1.status != :unmeasurable))
    %{met: met, measured: measured, rate: percent(met, measured)}
  end

  defp percent(_met, 0), do: nil
  defp percent(met, total), do: Float.round(met * 100 / total, 1)

  defp best_streak(chronological) do
    chronological
    |> Enum.reduce({0, 0}, fn
      %Result{status: :met}, {current, best} -> {current + 1, max(best, current + 1)}
      _result, {_current, best} -> {0, best}
    end)
    |> elem(1)
  end

  defp trend(measured) do
    recent = Enum.take(measured, @trend_window)
    previous = measured |> Enum.drop(@trend_window) |> Enum.take(@trend_window)

    if length(recent) >= @trend_min and length(previous) >= @trend_min do
      diff = rate(recent).rate - rate(previous).rate

      cond do
        diff >= @trend_points -> :up
        diff <= -@trend_points -> :down
        true -> :flat
      end
    end
  end

  defp history(chronological) do
    last = Enum.take(chronological, -@strip)

    if length(last) < @rolling do
      []
    else
      last
      |> Enum.chunk_every(@rolling, 1, :discard)
      |> Enum.map(&rate(&1).rate)
    end
  end

  defp baseline(%Goal{retroactive: true}, results) do
    case Enum.filter(results, & &1.before_goal?) do
      [] -> nil
      before -> rate(before)
    end
  end

  defp baseline(_goal, _results), do: nil

  # ---------------------------------------------------------------------------
  # Anzeige
  # ---------------------------------------------------------------------------

  @doc ~S|Ziel als Text, z. B. "CS @10 ≥ 70" oder "Kein Tod vor Min. 10".|
  @spec describe(Goal.t()) :: String.t()
  def describe(%Goal{kind: kind, target: target}) do
    case kind(kind) do
      nil ->
        "Unbekanntes Ziel"

      %{op: :no_death_before} = spec ->
        "#{spec.label} #{format_number(target, 0)}"

      spec ->
        "#{spec.label} #{symbol(spec.op)} #{format_number(target, spec.decimals)}#{spec.unit}"
    end
  end

  defp symbol(:gte), do: "≥"
  defp symbol(:lte), do: "≤"

  @doc ~S|Einschränkung als Text ("Ahri · Mid"), `nil` ohne. `names`: Champion-Anzeigenamen.|
  @spec restriction(Goal.t(), map()) :: String.t() | nil
  def restriction(%Goal{champion_name: champion, role: role}, names \\ %{}) do
    parts =
      [
        champion not in [nil, ""] && Map.get(names, champion, champion),
        role_label(blank_to_nil(role))
      ]
      |> Enum.filter(&is_binary/1)

    if parts == [], do: nil, else: Enum.join(parts, " · ")
  end

  @doc ~S|Ist-Wert als Text (z. B. "72", "6,8", "55 %", "erster Tod 6:12", "–").|
  @spec format_value(atom(), number() | :none | nil) :: String.t()
  def format_value(_kind, nil), do: "–"
  def format_value(:no_death_before, :none), do: "kein Tod vor 15:00"
  def format_value(:no_death_before, at_ms), do: "erster Tod #{clock(at_ms)}"

  def format_value(kind, value) do
    case kind(kind) do
      nil -> format_number(value, 0)
      spec -> format_number(value, spec.decimals) <> spec.unit
    end
  end

  @doc "Zielwert als Text fürs Formular (Dezimalkomma)."
  @spec format_target(Goal.t()) :: String.t()
  def format_target(%Goal{kind: kind, target: target}) do
    decimals = if spec = kind(kind), do: spec.decimals, else: 0
    format_number(target, decimals)
  end

  defp format_number(value, decimals) do
    if decimals > 0 and value == round(value) do
      PostGameCore.format(round(value), 0)
    else
      PostGameCore.format(value, decimals)
    end
  end

  defp clock(ms) do
    seconds = div(ms, 1000)

    "#{div(seconds, 60)}:#{seconds |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  # ---------------------------------------------------------------------------
  # Formular
  # ---------------------------------------------------------------------------

  @typedoc "Formularfehler je Feld (deutsche Texte)."
  @type errors :: %{optional(atom()) => String.t()}

  @doc """
  Neues Ziel aus Formular-Parametern (`"kind"`, `"target"`, `"champion_name"`, `"role"`,
  `"retroactive"`); `now` wird `created_at`.
  """
  @spec new_goal(map(), String.t(), DateTime.t()) :: {:ok, Goal.t()} | {:error, errors()}
  def new_goal(params, puuid, %DateTime{} = now) do
    kind = parse_kind(params["kind"])

    with {:ok, fields} <- validate(kind, params) do
      {:ok, struct!(Goal, Map.merge(fields, %{puuid: puuid, kind: kind, created_at: now}))}
    end
  end

  @doc """
  Änderungen an einem bestehenden Ziel (Zielwert, Einschränkung, rückwirkend). Der Zieltyp
  bleibt – ein anderer Typ wäre ein neues Ziel.
  """
  @spec changes(Goal.t(), map()) :: {:ok, map()} | {:error, errors()}
  def changes(%Goal{kind: kind}, params), do: validate(kind, params)

  defp validate(kind, params) do
    spec = kind && kind(kind)
    target = parse_number(params["target"])

    errors =
      %{}
      |> put_error(:kind, is_nil(spec), "Bitte einen Zieltyp wählen.")
      |> put_error(:target, spec && is_nil(target), "Bitte eine Zahl eingeben.")
      |> put_error(
        :target,
        spec && target && (target < spec.min or target > spec.max),
        spec && "Erlaubt: #{format_number(spec.min, 0)} bis #{format_number(spec.max, 0)}."
      )
      |> put_error(
        :role,
        params["role"] not in [nil, "" | Enum.map(@roles, &elem(&1, 0))],
        "Unbekannte Rolle."
      )

    if errors == %{} do
      {:ok,
       %{
         target: normalize_target(target, spec.decimals),
         champion_name: blank_to_nil(params["champion_name"]),
         role: blank_to_nil(params["role"]),
         retroactive: params["retroactive"] in ["true", "on", true]
       }}
    else
      {:error, errors}
    end
  end

  defp put_error(errors, field, true, message), do: Map.put_new(errors, field, message)
  defp put_error(errors, _field, _condition, _message), do: errors

  defp normalize_target(target, 0), do: round(target) * 1.0
  defp normalize_target(target, decimals), do: Float.round(target * 1.0, decimals)

  @doc ~S|Zahl aus Formulartext ("7", "6,5", "-200"); sonst `nil`.|
  @spec parse_number(term()) :: float() | nil
  def parse_number(number) when is_number(number), do: number * 1.0

  def parse_number(text) when is_binary(text) do
    case text |> String.trim() |> String.replace(",", ".") |> Float.parse() do
      {value, ""} -> value
      _ -> nil
    end
  end

  def parse_number(_other), do: nil

  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value
end
