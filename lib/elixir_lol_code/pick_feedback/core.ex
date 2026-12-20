defmodule ElixirLolCode.PickFeedback.Core do
  @moduledoc """
  Functional Core der Rückmeldung „Wie gut ist der Picker?“ – rein, ohne IO und ohne Uhr.

  ## Mitschreiben (`track/3`)
  Die Champion-Auswahl ruft `track/3` bei jeder neuen Session bzw. neuen Vorschlägen auf.
  Sobald der eigene Pick gelockt ist UND Vorschläge angezeigt werden, kommt GENAU EINMAL
  eine Mitschrift (`Snapshot` ohne `puuid`/`locked_at` – die setzt die Shell) zurück:
  die angezeigten Top-#{5} Vorschläge (Pool-Picks, Konter, Blind-Picks gemischt nach Score),
  der Rang des gelockten Champions darin und der eigene Bann samt den Bann-Vorschlägen, die
  VOR dem Bann zu sehen waren. Ohne angezeigte Vorschläge gibt es nichts zu bewerten → keine
  Mitschrift.

  ## Dieselbe Auswahl (`replaces/3`)
  Liegt eine Mitschrift desselben Spielers weniger als #{div(600, 60)} Minuten zurück, ist es
  dieselbe Champion-Auswahl (zweite offene Seite, Neuladen) oder sie wurde abgebrochen
  (Dodge, Remake mit neuer Auswahl) → die neue ersetzt die alte. So entsteht je Auswahl eine Zeile.

  ## Zuordnung (`match/2`) – beim Lesen
  Mitschrift ↔ gespeichertes Solo/Duo-Spiel: gleicher eigener Champion (normalisiert) und
  Spielstart von #{div(120, 60)} Minuten vor bis #{div(720, 60)} Minuten nach dem Lock (Rest der
  Auswahl + Ladebildschirm; etwas Spielraum für Uhrabweichungen). Mehrere Kandidaten → das
  zeitlich nächste Paar zuerst, jedes Spiel und jede Mitschrift höchstens einmal. Remakes
  werden zugeordnet (damit sie keine andere Mitschrift „stehlen“), aber nicht gewertet.

  Warum beim Lesen statt beim Sync: keine zweite Wahrheit in der Datenbank, Regeln änderbar
  ohne Migration, der Sync bleibt unberührt – und das Zuordnen von einigen hundert
  Mitschriften ist billig.

  ## Auswertung (`evaluate/2`)
  Winrate (+ vorsichtige Winrate, Wilson) bei Top-1 gefolgt, Top-3 gefolgt, eigener Pick
  außerhalb der Vorschläge; gefolgte je Art und mit/ohne bekannten Lane-Gegner; Kalibrierung
  der Scores in Buckets. Unter #{20} Spielen (Teilgruppen #{10}) „noch zu wenige Spiele“.
  """

  alias ElixirLolCode.ChampSelect.Session
  alias ElixirLolCode.Insights.Core, as: InsightsCore
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.PickFeedback.{Pair, Report, Snapshot, Stat, Tracker}

  @top 5
  @ban_shown 3
  @same_select_s 600
  @match_before_s 120
  @match_after_s 720
  @min_games 20
  @min_sub 10
  @buckets [
    {:low, "unter 48 %", nil, 48},
    {:even, "48–52 %", 48, 52},
    {:good, "52–56 %", 52, 56},
    {:high, "ab 56 %", 56, nil}
  ]
  @kinds [:pool, :counter, :blind]

  @doc "Mindestspiele für die Hauptgruppen bzw. Teilgruppen/Buckets."
  @spec min_games() :: {pos_integer(), pos_integer()}
  def min_games, do: {@min_games, @min_sub}

  # ---------------------------------------------------------------------------
  # Mitschreiben
  # ---------------------------------------------------------------------------

  @doc """
  Nächster Zustand der Mitschrift für `session` und die gerade angezeigten Vorschläge
  `advice` (`ChampSelect.Advice` oder `nil`, solange sie berechnet werden).
  Liefert `{tracker, snapshot | nil}`; der Snapshot kommt genau einmal je Lock.
  """
  @spec track(Tracker.t(), Session.t(), map() | nil) :: {Tracker.t(), Snapshot.t() | nil}
  def track(%Tracker{} = tracker, %Session{} = session, advice) do
    tracker = track_ban(tracker, session, advice)

    cond do
      tracker.recorded? ->
        {tracker, nil}

      session.locked? and is_binary(session.my_champion) and advice != nil and
          suggestions(advice) != [] ->
        {%{tracker | recorded?: true}, snapshot(session, advice, tracker)}

      true ->
        {tracker, nil}
    end
  end

  defp track_ban(%Tracker{ban: nil} = tracker, %Session{my_ban: nil}, advice)
       when advice != nil do
    shown = advice |> Map.get(:bans, []) |> Enum.map(& &1.champion) |> Enum.take(@ban_shown)
    %{tracker | ban_shown: shown}
  end

  defp track_ban(%Tracker{ban: nil} = tracker, %Session{my_ban: ban}, _advice)
       when is_binary(ban),
       do: %{tracker | ban: {ban, tracker.ban_shown}}

  defp track_ban(tracker, _session, _advice), do: tracker

  @doc """
  Mitschrift aus Session, Vorschlägen und Bann-Zustand (ohne `puuid`/`locked_at`).
  """
  @spec snapshot(Session.t(), map(), Tracker.t()) :: Snapshot.t()
  def snapshot(%Session{} = session, advice, %Tracker{} = tracker) do
    shown = suggestions(advice)
    mine = normalize(session.my_champion)
    index = Enum.find_index(shown, &(normalize(&1.champion) == mine))
    chosen = index && Enum.at(shown, index)
    {ban, ban_suggestions} = tracker.ban || {nil, []}

    %Snapshot{
      puuid: nil,
      role: Map.get(advice, :role) || session.role,
      opponent: Map.get(advice, :opponent),
      champion: session.my_champion,
      suggestions: shown,
      rank: index && index + 1,
      score: chosen && chosen.score,
      kind: chosen && chosen.kind,
      ban: ban,
      ban_suggestions: ban_suggestions,
      ban_rank: ban_rank(ban, ban_suggestions)
    }
  end

  defp ban_rank(nil, _shown), do: nil

  defp ban_rank(ban, shown) do
    case Enum.find_index(shown, &(normalize(&1) == normalize(ban))) do
      nil -> nil
      index -> index + 1
    end
  end

  @doc """
  Die angezeigten Vorschläge als `%{champion, score, kind}`, höchster Score zuerst, max. #{@top}:
  Pool-Picks (`advice.picks`, Art aus `kind` des Vorschlags, sonst `:pool`), Konter
  (`advice.counters`) und – falls vorhanden – Blind-Picks (`advice.blind`).
  """
  @spec suggestions(map() | nil) :: [Snapshot.suggestion()]
  def suggestions(nil), do: []

  def suggestions(advice) do
    picks = for s <- Map.get(advice, :picks, []), do: entry(s, kind(s, :pool))
    counters = for s <- Map.get(advice, :counters, []), do: entry(s, :counter)
    blind = for s <- blind_picks(Map.get(advice, :blind)), do: entry(s, :blind)

    (picks ++ counters ++ blind)
    |> Enum.filter(&(is_binary(&1.champion) and is_number(&1.score)))
    |> Enum.sort_by(&(-&1.score))
    |> Enum.uniq_by(&normalize(&1.champion))
    |> Enum.take(@top)
  end

  # `advice.blind` ist ein `PickHelper.Blind.Result` (Kandidaten in `picks`) oder `nil`.
  defp blind_picks(%{picks: picks}) when is_list(picks), do: picks
  defp blind_picks(picks) when is_list(picks), do: picks
  defp blind_picks(_), do: []

  defp entry(suggestion, kind),
    do: %{champion: suggestion.champion, score: round1(suggestion.score), kind: kind}

  defp kind(suggestion, default) do
    case Map.get(suggestion, :kind) do
      kind when kind in @kinds -> kind
      _ -> default
    end
  end

  @doc """
  Die Mitschrift aus `snapshots` (desselben Spielers), die eine neue zum Zeitpunkt `now`
  ersetzen soll – die jüngste der letzten #{div(@same_select_s, 60)} Minuten – oder `nil`.
  """
  @spec replaces([Snapshot.t()], DateTime.t()) :: Snapshot.t() | nil
  def replaces(snapshots, %DateTime{} = now) do
    snapshots
    |> Enum.filter(fn %Snapshot{locked_at: at} ->
      at != nil and DateTime.diff(now, at, :second) in 0..@same_select_s
    end)
    |> Enum.max_by(& &1.locked_at, DateTime, fn -> nil end)
  end

  # ---------------------------------------------------------------------------
  # Zuordnung
  # ---------------------------------------------------------------------------

  @doc """
  Ordnet Mitschriften gespeicherten Spielen zu (Regel siehe Moduldoku). Liefert die Paare,
  jüngstes Spiel zuerst – inklusive Remakes (`evaluate/2` lässt sie weg).
  """
  @spec match([Snapshot.t()], [PlayerGame.t()]) :: [Pair.t()]
  def match(snapshots, games) do
    games = Enum.filter(games, &(&1.started_at != nil and is_binary(&1.champion_name)))
    by_champion = Enum.group_by(games, &normalize(&1.champion_name))

    snapshots
    |> Enum.filter(&(&1.locked_at != nil and is_binary(&1.champion)))
    |> Enum.flat_map(fn snapshot ->
      for game <- Map.get(by_champion, normalize(snapshot.champion), []),
          diff = DateTime.diff(game.started_at, snapshot.locked_at, :second),
          diff >= -@match_before_s and diff <= @match_after_s,
          do: {abs(diff), snapshot, game}
    end)
    |> Enum.sort_by(fn {distance, snapshot, game} ->
      {distance, snapshot.id || 0, game.match_id}
    end)
    |> Enum.reduce({[], MapSet.new(), MapSet.new()}, fn {_d, snapshot, game},
                                                        {pairs, used_s, used_g} ->
      skey = snapshot_key(snapshot)

      if MapSet.member?(used_s, skey) or MapSet.member?(used_g, game.match_id) do
        {pairs, used_s, used_g}
      else
        {[%Pair{snapshot: snapshot, game: game} | pairs], MapSet.put(used_s, skey),
         MapSet.put(used_g, game.match_id)}
      end
    end)
    |> elem(0)
    |> Enum.sort_by(& &1.game.started_at, {:desc, DateTime})
  end

  defp snapshot_key(%Snapshot{id: id}) when id != nil, do: id
  defp snapshot_key(%Snapshot{} = s), do: {s.locked_at, s.champion}

  # ---------------------------------------------------------------------------
  # Auswertung
  # ---------------------------------------------------------------------------

  @doc """
  Auswertung aller Mitschriften `snapshots` mit den zugeordneten `pairs` (`match/2`).
  """
  @spec evaluate([Snapshot.t()], [Pair.t()]) :: Report.t()
  def evaluate(snapshots, pairs) do
    played = Enum.reject(pairs, & &1.game.remake)
    followed = Enum.filter(played, &(&1.snapshot.rank != nil))
    own = Enum.filter(played, &(&1.snapshot.rank == nil))

    groups = [
      %{
        key: :top1,
        label: "Top-Vorschlag gespielt",
        stat: stat(Enum.filter(followed, &(&1.snapshot.rank == 1)), @min_games)
      },
      %{
        key: :top3,
        label: "Einen der Top 3 gespielt",
        stat: stat(Enum.filter(followed, &(&1.snapshot.rank <= 3)), @min_games)
      },
      %{key: :own, label: "Eigener Pick (nicht vorgeschlagen)", stat: stat(own, @min_games)}
    ]

    {predicted, actual, verdict} = verdict(followed)

    %Report{
      snapshots: length(snapshots),
      games: length(played),
      groups: groups,
      by_kind:
        for kind <- @kinds,
            subset = Enum.filter(followed, &(&1.snapshot.kind == kind)),
            subset != [] or kind != :blind do
          %{kind: kind, label: kind_label(kind), stat: stat(subset, @min_sub)}
        end,
      by_opponent:
        for known? <- [true, false] do
          subset = Enum.filter(played, &(is_binary(&1.snapshot.opponent) == known?))

          %{
            known?: known?,
            label: if(known?, do: "Lane-Gegner bekannt", else: "Lane-Gegner unbekannt"),
            followed: stat(Enum.filter(subset, &(&1.snapshot.rank != nil)), @min_sub),
            own: stat(Enum.filter(subset, &(&1.snapshot.rank == nil)), @min_sub)
          }
        end,
      calibration: calibration(followed),
      verdict: verdict,
      predicted: predicted,
      actual: actual,
      bans: bans(snapshots),
      summary: summary(groups, verdict, predicted, actual, length(played))
    }
  end

  @doc "Winrate einer Paar-Liste mit Mindestspielzahl `min`."
  @spec stat([Pair.t()], non_neg_integer()) :: Stat.t()
  def stat(pairs, min) do
    games = length(pairs)
    wins = Enum.count(pairs, & &1.game.win)

    if games == 0 do
      %Stat{min_games: min}
    else
      %Stat{
        wins: wins,
        games: games,
        win_rate: round1(wins * 100 / games),
        confidence: round1(InsightsCore.wilson_lower_bound(wins, games) * 100),
        upper: round1((1 - InsightsCore.wilson_lower_bound(games - wins, games)) * 100),
        min_games: min,
        enough?: games >= min
      }
    end
  end

  defp calibration(followed) do
    for {key, label, from, to} <- @buckets do
      subset =
        Enum.filter(followed, fn %{snapshot: %{score: score}} ->
          is_number(score) and (from == nil or score >= from) and (to == nil or score < to)
        end)

      %{
        key: key,
        label: label,
        games: length(subset),
        predicted: mean_score(subset),
        stat: stat(subset, @min_sub)
      }
    end
  end

  defp verdict(followed) do
    scored = Enum.filter(followed, &is_number(&1.snapshot.score))
    actual = stat(scored, @min_games)
    predicted = mean_score(scored)

    verdict =
      cond do
        not actual.enough? -> :too_few
        predicted > actual.upper -> :optimistic
        predicted < actual.confidence -> :pessimistic
        true -> :fair
      end

    {predicted, actual, verdict}
  end

  defp mean_score([]), do: nil

  defp mean_score(pairs),
    do: round1(Enum.sum_by(pairs, & &1.snapshot.score) / length(pairs))

  defp bans(snapshots) do
    known = Enum.filter(snapshots, &(is_binary(&1.ban) and &1.ban_suggestions != []))
    %{total: length(known), recommended: Enum.count(known, &(&1.ban_rank != nil))}
  end

  defp summary(groups, verdict, predicted, actual, games) do
    [top3, own] = Enum.map([:top3, :own], fn key -> Enum.find(groups, &(&1.key == key)).stat end)

    parts =
      [
        top3.enough? &&
          %{tone: tone(top3), text: "Vorschlag gespielt: #{pct(top3.win_rate)} (#{top3.games})"},
        own.enough? &&
          %{tone: tone(own), text: "Eigene Picks: #{pct(own.win_rate)} (#{own.games})"},
        verdict_part(verdict, predicted, actual)
      ]
      |> Enum.filter(& &1)

    case parts do
      [] -> [%{tone: :neutral, text: "Noch zu wenige Spiele (#{games}/#{@min_games})"}]
      parts -> parts
    end
  end

  defp verdict_part(:optimistic, predicted, actual),
    do: %{
      tone: :negative,
      text:
        "Scores zu optimistisch (Ø #{pct(predicted)} erwartet, #{pct(actual.win_rate)} gewonnen)"
    }

  defp verdict_part(:pessimistic, predicted, actual),
    do: %{
      tone: :positive,
      text:
        "Scores eher zu vorsichtig (Ø #{pct(predicted)} erwartet, #{pct(actual.win_rate)} gewonnen)"
    }

  defp verdict_part(:fair, _predicted, _actual),
    do: %{tone: :neutral, text: "Scores passen zur echten Winrate"}

  defp verdict_part(:too_few, _predicted, _actual), do: nil

  defp tone(%Stat{win_rate: rate}) when rate >= 50, do: :positive
  defp tone(%Stat{}), do: :negative

  @doc "Anzeigename einer Vorschlagsart."
  @spec kind_label(Snapshot.kind() | nil) :: String.t()
  def kind_label(:pool), do: "Pool"
  def kind_label(:counter), do: "Konter"
  def kind_label(:blind), do: "Blind-Pick"
  def kind_label(_kind), do: "–"

  # ---------------------------------------------------------------------------
  # Spielauswertung
  # ---------------------------------------------------------------------------

  @doc """
  Zeile für die Spielauswertung des Spiels `match_id` aus den Paaren (`match/2`) oder
  `nil` ohne Mitschrift. `names`: `%{id => Anzeigename}`.
  Liefert `%{followed?, text, ban}` (`ban` = Satz zum eigenen Bann oder `nil`).
  """
  @spec game_line([Pair.t()], String.t(), map()) ::
          %{followed?: boolean(), text: String.t(), ban: String.t() | nil} | nil
  def game_line(pairs, match_id, names \\ %{}) do
    case Enum.find(pairs, &(&1.game.match_id == match_id)) do
      nil -> nil
      %Pair{snapshot: snapshot} -> line(snapshot, names)
    end
  end

  defp line(%Snapshot{rank: nil} = s, names) do
    top =
      case s.suggestions do
        [first | _] -> " – Top-Vorschlag war #{name(names, first.champion)} (#{pct(first.score)})"
        [] -> ""
      end

    %{followed?: false, text: "Eigener Pick, nicht empfohlen" <> top, ban: ban_line(s, names)}
  end

  defp line(%Snapshot{} = s, names) do
    kind = if s.kind in [:counter, :blind], do: ", #{kind_label(s.kind)}", else: ""

    %{
      followed?: true,
      text: "Du bist dem Picker gefolgt (Rang #{s.rank}, Score #{pct(s.score)}#{kind})",
      ban: ban_line(s, names)
    }
  end

  defp ban_line(%Snapshot{ban: nil}, _names), do: nil

  defp ban_line(%Snapshot{ban: ban, ban_suggestions: []}, names),
    do: "Bann: #{name(names, ban)}"

  defp ban_line(%Snapshot{ban: ban, ban_rank: nil}, names),
    do: "Bann: #{name(names, ban)} – nicht unter den Bann-Vorschlägen"

  defp ban_line(%Snapshot{ban: ban, ban_rank: rank}, names),
    do: "Bann: #{name(names, ban)} – empfohlen (Rang #{rank})"

  # ---------------------------------------------------------------------------
  # Helfer
  # ---------------------------------------------------------------------------

  @doc "Champion-Name zum Vergleichen (klein, nur Buchstaben/Ziffern)."
  @spec normalize(String.t() | nil) :: String.t() | nil
  def normalize(nil), do: nil
  def normalize(name), do: name |> String.downcase() |> String.replace(~r/[^a-z0-9]/u, "")

  defp name(names, id), do: Map.get(names, id, id)

  defp round1(value), do: Float.round(value / 1, 1)

  @doc "Prozent ganzzahlig: `\"56 %\"`."
  @spec pct(number() | nil) :: String.t()
  def pct(nil), do: "–"
  def pct(value), do: "#{round(value)} %"
end
