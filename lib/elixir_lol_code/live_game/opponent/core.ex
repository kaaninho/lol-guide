defmodule ElixirLolCode.LiveGame.Opponent.Core do
  @moduledoc """
  Functional Core für den Gegner-Steckbrief im Live-Spiel. Nur reine Funktionen;
  Zeit (`now`) kommt als Argument.

  Eingaben: der Gegner als `LiveGame.Participant` (Rang ist dort schon geladen), das
  Ergebnis von champion-mastery-v4 `by-champion` und die rohen match-v5-Matches seiner
  letzten Solo/Duo-Spiele (höchstens `recent_games/0`).

  ## Labels (Schwellen als Modulattribute)

    * „One-Trick“: ≥ 70 % der ausgewerteten Spiele (mind. 5) auf dem Champion.
    * „Erstes Mal auf dem Champion“: Mastery < 10.000 Punkte und kein Spiel darauf in den
      ausgewerteten Spielen (mind. 1 ausgewertetes Spiel, Mastery geladen).
    * „Siegesserie N“ ab 5, „Niederlagenserie N“ ab 4 Spielen in Folge (alle Champions).
    * „Auto-Fill?“: Hauptrolle (häufigste Rolle in mind. 5 Spielen, Anteil ≥ 50 %) passt nicht
      zur vermuteten Rolle in diesem Spiel (Zerschmettern ↔ Jungle bzw. häufigste Rolle auf
      dem Champion).
    * „Viele Spiele heute“: ≥ 6 Spiele, die in den letzten 24 h vor `now` endeten.

  Die Einordnung (`summary`) ist der erste passende Satz in der Reihenfolge
  One-Trick, Erstes Mal, Auto-Fill, Niederlagenserie, Siegesserie, viel Erfahrung, Rest.
  """

  alias ElixirLolCode.LiveGame.{OpponentLabel, OpponentProfile, Participant}
  alias ElixirLolCode.Matches.Core, as: Matches
  alias ElixirLolCode.Matches.PlayerGame

  @queue_id 420
  @recent_games 20

  @min_sample 5
  @one_trick_share 0.7
  @first_time_max_points 10_000
  @experienced_points 100_000
  @win_streak_min 5
  @loss_streak_min 4
  @many_games_today 6
  @today_window_seconds 24 * 60 * 60
  @main_role_share 0.5
  @jungle "JUNGLE"

  @roles %{
    "TOP" => "Top",
    "JUNGLE" => "Jungle",
    "MIDDLE" => "Mid",
    "BOTTOM" => "Bot",
    "UTILITY" => "Support"
  }

  @type mastery_result :: {:ok, map()} | {:error, term()}

  @type input :: %{
          required(:mastery) => mastery_result(),
          required(:raw_matches) => [map()],
          required(:now) => DateTime.t(),
          optional(:missing_games) => non_neg_integer()
        }

  @doc "Wie viele der letzten Solo/Duo-Spiele ausgewertet werden (= max. Match-Abrufe)."
  @spec recent_games() :: pos_integer()
  def recent_games, do: @recent_games

  @doc "Seiten-Abfrage für match-v5 ids: die letzten `recent_games/0` Solo/Duo-Spiele."
  @spec match_ids_page_opts() :: ElixirLolCode.Ports.RiotApi.page_opts()
  def match_ids_page_opts,
    do: %{start: 0, count: @recent_games, queue: @queue_id, start_time: nil}

  @doc """
  IDs, die noch von Riot geladen werden müssen: höchstens `recent_games/0`, ohne bereits
  gespeicherte (`stored` = `%{match_id => raw}` aus dem MatchStore), Reihenfolge bleibt.
  """
  @spec ids_to_fetch([String.t()], %{optional(String.t()) => map()}) :: [String.t()]
  def ids_to_fetch(ids, stored) do
    ids
    |> Enum.take(@recent_games)
    |> Enum.reject(&Map.has_key?(stored, &1))
  end

  @doc """
  Baut den Steckbrief. `mastery`: `{:ok, roh}`, `{:error, :not_found}` (nie gespielt → 0 Punkte)
  oder ein anderer Fehler (→ `mastery_status: :error`). `raw_matches`: rohe match-v5-Maps in
  beliebiger Reihenfolge; nur Solo/Duo-Spiele des Gegners ohne Remakes zählen, die neuesten
  `recent_games/0`.
  """
  @spec build(Participant.t(), input()) :: OpponentProfile.t()
  def build(%Participant{} = participant, %{mastery: mastery, raw_matches: raw, now: now} = input) do
    {mastery_status, level, points} = mastery(mastery)
    games = player_games(raw, participant.puuid)
    on_champion = Enum.filter(games, &same_champion?(&1.champion_name, participant.champion_id))
    {main_role, main_role_games} = main_role(games)

    profile = %OpponentProfile{
      puuid: participant.puuid,
      game_name: participant.game_name,
      tag_line: participant.tag_line,
      champion_key: participant.champion_key,
      champion_id: participant.champion_id,
      champion_name: participant.champion_name,
      solo_rank: participant.solo_rank,
      rank_status: participant.rank_status,
      mastery_status: mastery_status,
      mastery_level: level,
      mastery_points: points,
      games: length(games),
      missing_games: Map.get(input, :missing_games, 0),
      games_last_24h: games_since(games, DateTime.add(now, -@today_window_seconds, :second)),
      streak: streak(games),
      main_role: main_role,
      main_role_games: main_role_games,
      expected_role: expected_role(participant, on_champion)
    }

    profile = struct(profile, champion_stats(on_champion))
    labels = labels(profile, participant)
    %{profile | labels: labels, summary: summary(profile, labels)}
  end

  @doc "Deutscher Name einer `teamPosition` (unbekannt → unverändert, nil → nil)."
  @spec role_label(String.t() | nil) :: String.t() | nil
  def role_label(nil), do: nil
  def role_label(role), do: Map.get(@roles, role, role)

  # -- Eingaben -----------------------------------------------------------------

  defp mastery({:ok, raw}) when is_map(raw),
    do: {:ok, non_neg(raw["championLevel"]), non_neg(raw["championPoints"])}

  defp mastery({:error, :not_found}), do: {:ok, 0, 0}
  defp mastery(_error), do: {:error, 0, 0}

  defp player_games(raw_matches, puuid) do
    raw_matches
    |> Enum.flat_map(fn raw ->
      case Matches.to_player_games(raw, nil, "") do
        {:ok, games} -> Enum.filter(games, &(&1.puuid == puuid))
        {:error, _} -> []
      end
    end)
    |> Enum.filter(&(&1.queue_id == @queue_id and &1.remake != true))
    |> Enum.uniq_by(& &1.match_id)
    |> Enum.sort_by(&sort_key/1, :desc)
    |> Enum.take(@recent_games)
  end

  defp sort_key(%PlayerGame{} = g) do
    case g.ended_at || g.started_at do
      %DateTime{} = at -> DateTime.to_unix(at)
      nil -> 0
    end
  end

  # -- Kennzahlen -------------------------------------------------------------------

  defp champion_stats([]), do: %{}

  defp champion_stats(games) do
    n = length(games)
    wins = Enum.count(games, & &1.win)
    kills = sum(games, :kills)
    deaths = sum(games, :deaths)
    assists = sum(games, :assists)

    %{
      champion_games: n,
      champion_wins: wins,
      champion_win_rate: percent(wins, n),
      kda: Float.round((kills + assists) / max(deaths, 1), 2),
      avg_kills: Float.round(kills / n, 1),
      avg_deaths: Float.round(deaths / n, 1),
      avg_assists: Float.round(assists / n, 1)
    }
  end

  defp streak([]), do: nil

  defp streak([first | _] = games) do
    n = games |> Enum.take_while(&(&1.win == first.win)) |> length()
    {if(first.win, do: :win, else: :loss), n}
  end

  defp games_since(games, since) do
    Enum.count(games, fn g ->
      at = g.ended_at || g.started_at
      match?(%DateTime{}, at) and DateTime.compare(at, since) != :lt
    end)
  end

  defp main_role(games) do
    case most_common_role(games) do
      {role, count} when length(games) >= @min_sample ->
        if count / length(games) >= @main_role_share, do: {role, count}, else: {nil, 0}

      _ ->
        {nil, 0}
    end
  end

  defp expected_role(%Participant{smite?: true}, _on_champion), do: @jungle

  defp expected_role(_participant, on_champion) do
    case most_common_role(on_champion) do
      {role, _count} -> role
      nil -> nil
    end
  end

  # Häufigste Rolle (Gleichstand → alphabetisch, damit das Ergebnis stabil ist).
  defp most_common_role(games) do
    games
    |> Enum.map(& &1.team_position)
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.frequencies()
    |> Enum.sort_by(fn {role, count} -> {-count, role} end)
    |> List.first()
  end

  # -- Labels -----------------------------------------------------------------------

  defp labels(profile, participant) do
    [
      one_trick?(profile) && label(:one_trick, "One-Trick", :danger),
      first_time?(profile) && label(:first_time, "Erstes Mal auf dem Champion", :chance),
      streak_label(profile.streak),
      autofill?(profile, participant) && label(:autofill, "Auto-Fill?", :chance),
      profile.games_last_24h >= @many_games_today &&
        label(:many_games_today, "Viele Spiele heute", :info)
    ]
    |> Enum.filter(& &1)
  end

  defp label(key, text, tone), do: %OpponentLabel{key: key, text: text, tone: tone}

  defp one_trick?(%{games: games, champion_games: on_champion}),
    do: games >= @min_sample and on_champion / games >= @one_trick_share

  defp first_time?(%{mastery_status: :ok} = p),
    do: p.games > 0 and p.champion_games == 0 and p.mastery_points < @first_time_max_points

  defp first_time?(_profile), do: false

  defp streak_label({:win, n}) when n >= @win_streak_min,
    do: label(:win_streak, "Siegesserie #{n}", :warning)

  defp streak_label({:loss, n}) when n >= @loss_streak_min,
    do: label(:loss_streak, "Niederlagenserie #{n}", :chance)

  defp streak_label(_streak), do: false

  defp autofill?(%{main_role: nil}, _participant), do: false

  defp autofill?(%{main_role: main} = profile, participant) do
    cond do
      participant.smite? -> main != @jungle
      main == @jungle -> true
      profile.expected_role != nil -> profile.expected_role != main
      true -> false
    end
  end

  # -- Einordnung ---------------------------------------------------------------------

  defp summary(p, labels) do
    keys = Enum.map(labels, & &1.key)
    champion = p.champion_name || "diesem Champion"

    cond do
      :one_trick in keys and p.mastery_points >= @experienced_points ->
        "Spielt #{champion} seit langem (#{points(p.mastery_points)} Punkte, " <>
          "#{p.champion_games} der letzten #{p.games} Spiele) – nicht unterschätzen."

      :one_trick in keys ->
        "Spielt fast nur #{champion} (#{p.champion_games} der letzten #{p.games} Spiele) – " <>
          "nicht unterschätzen."

      :first_time in keys ->
        "Spielt #{champion} wohl zum ersten Mal (#{points(p.mastery_points)} Punkte, " <>
          "keines der letzten #{p.games} Spiele) – früh Druck machen."

      :autofill in keys ->
        "Spielt vermutlich nicht die Hauptrolle (sonst #{role_label(p.main_role)}) – " <>
          "in der Lane früh testen."

      :loss_streak in keys ->
        "Hat die letzten #{elem(p.streak, 1)} Spiele verloren – womöglich auf Tilt."

      :win_streak in keys ->
        "#{elem(p.streak, 1)} Siege in Folge – ist gerade in Form."

      p.mastery_status == :ok and p.mastery_points >= @experienced_points ->
        "Erfahren auf #{champion} (#{points(p.mastery_points)} Punkte), " <>
          "#{p.champion_games} der letzten #{p.games} Spiele darauf."

      p.champion_games > 0 ->
        "#{p.champion_games} der letzten #{p.games} Spiele auf #{champion}, " <>
          "Winrate #{fmt(p.champion_win_rate)} %."

      p.games > 0 ->
        "Hat #{champion} in den letzten #{p.games} Solo/Duo-Spielen nicht gespielt."

      true ->
        "Keine aktuellen Solo/Duo-Spiele – zu wenig Daten für eine Einordnung."
    end
  end

  @doc "Mastery-Punkte kurz: 950, 31k, 312k, 1,2 Mio."
  @spec points(non_neg_integer()) :: String.t()
  def points(n) when n >= 1_000_000, do: "#{fmt(Float.round(n / 1_000_000, 1))} Mio."
  def points(n) when n >= 1_000, do: "#{div(n, 1_000)}k"
  def points(n), do: to_string(n)

  # -- Helfer -----------------------------------------------------------------------

  defp same_champion?(a, b) when is_binary(a) and is_binary(b),
    do: String.downcase(a) == String.downcase(b)

  defp same_champion?(_a, _b), do: false

  defp sum(games, field), do: games |> Enum.map(&(Map.get(&1, field) || 0)) |> Enum.sum()

  defp percent(_part, 0), do: 0.0
  defp percent(part, total), do: Float.round(part * 100 / total, 1)

  defp fmt(value) when is_float(value),
    do: value |> :erlang.float_to_binary(decimals: 1) |> String.replace(".", ",")

  defp non_neg(value) when is_integer(value) and value >= 0, do: value
  defp non_neg(_value), do: 0
end
