defmodule ElixirLolCode.RankHistory.Core do
  @moduledoc """
  Functional Core des LP-/Rangverlaufs: Momentaufnahmen aus Ranglisten-Einträgen,
  Änderungserkennung, durchgehende LP-Skala und das Chart-Modell inkl. Marker.

  ## Durchgehende LP-Skala

  Damit ein Verlauf über Tier-Grenzen hinweg als eine Linie gezeichnet werden kann,
  wird jeder Rang auf eine Zahl abgebildet:

    * Iron IV mit 0 LP = 0; jede Division darüber +100
      (Iron III = 100, …, Iron I = 300, Bronze IV = 400, …, Diamond I = 2700).
      `score = tier_index * 400 + division_index * 100 + LP`
    * Ab Master gibt es keine Divisionen mehr und die LP laufen über Master,
      Grandmaster und Challenger durch (die Schwellen von GM/Challenger schwanken):
      `score = 2800 + LP` für alle drei Apex-Tiers.

  Kein IO, keine Zeit, kein Logger – Zeitpunkte kommen als Argument.
  """

  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Profiles.RankedEntry
  alias ElixirLolCode.RankHistory.{Chart, Snapshot}

  @tiers ~w(IRON BRONZE SILVER GOLD PLATINUM EMERALD DIAMOND)
  @apex_tiers ~w(MASTER GRANDMASTER CHALLENGER)
  @divisions ~w(IV III II I)
  @division_lp 100
  @tier_lp 400
  @master_base length(@tiers) * @tier_lp
  @max_ticks 10
  @min_streak 3

  @doc "Queues, für die ein Verlauf aufgezeichnet wird."
  @spec queues() :: [Snapshot.queue()]
  def queues, do: [:solo_duo, :flex]

  @doc "Basis der Apex-Tiers (Master+ 0 LP) auf der LP-Skala."
  @spec master_base() :: non_neg_integer()
  def master_base, do: @master_base

  # --- Aufnahmen ------------------------------------------------------------

  @doc """
  Momentaufnahme aus einem Ranglisten-Eintrag. `:skip` für andere Queues oder
  Einträge ohne (bekanntes) Tier.
  """
  @spec snapshot(RankedEntry.t(), String.t(), DateTime.t()) :: {:ok, Snapshot.t()} | :skip
  def snapshot(%RankedEntry{queue: queue, tier: tier} = entry, puuid, %DateTime{} = recorded_at)
      when queue in [:solo_duo, :flex] and is_binary(tier) do
    if known_tier?(tier) do
      {:ok,
       %Snapshot{
         puuid: puuid,
         queue: queue,
         tier: tier,
         rank: if(tier in @apex_tiers, do: nil, else: entry.rank),
         league_points: entry.league_points || 0,
         wins: entry.wins || 0,
         losses: entry.losses || 0,
         recorded_at: recorded_at
       }}
    else
      :skip
    end
  end

  def snapshot(_entry, _puuid, _recorded_at), do: :skip

  @doc "Alle aufzeichnungswürdigen Aufnahmen aus den Ranglisten-Einträgen eines Spielers."
  @spec snapshots([RankedEntry.t()], String.t(), DateTime.t()) :: [Snapshot.t()]
  def snapshots(entries, puuid, recorded_at) when is_list(entries) do
    for entry <- entries, {:ok, snapshot} <- [snapshot(entry, puuid, recorded_at)], do: snapshot
  end

  @doc """
  Soll `current` gespeichert werden? Ja, wenn es keine vorherige Aufnahme gibt oder sich
  Tier, Rang, LP, Siege oder Niederlagen geändert haben (der Zeitpunkt zählt nicht).
  """
  @spec changed?(Snapshot.t() | nil, Snapshot.t()) :: boolean()
  def changed?(nil, %Snapshot{}), do: true

  def changed?(%Snapshot{} = previous, %Snapshot{} = current),
    do: comparable(previous) != comparable(current)

  defp comparable(%Snapshot{} = s), do: {s.tier, s.rank, s.league_points, s.wins, s.losses}

  # --- LP-Skala --------------------------------------------------------------

  @doc "Position einer Aufnahme auf der durchgehenden LP-Skala (siehe Moduldoku)."
  @spec score(Snapshot.t()) :: non_neg_integer() | nil
  def score(%Snapshot{tier: tier, rank: rank, league_points: lp}), do: score(tier, rank, lp)

  @spec score(String.t(), String.t() | nil, non_neg_integer() | nil) :: non_neg_integer() | nil
  def score(tier, _rank, lp) when tier in @apex_tiers, do: @master_base + (lp || 0)

  def score(tier, rank, lp) do
    with tier_index when is_integer(tier_index) <- Enum.find_index(@tiers, &(&1 == tier)),
         division when is_integer(division) <- Enum.find_index(@divisions, &(&1 == rank)) do
      tier_index * @tier_lp + division * @division_lp + (lp || 0)
    else
      _ -> nil
    end
  end

  @doc """
  Achsenmarke zu einem Skalenwert: unterhalb von Master die Division, deren 0-LP-Grenze
  bei/unter `score` liegt (`major` an Tier-Grenzen); ab Master `tier: "MASTER"` mit LP.
  """
  @spec tick(non_neg_integer()) :: Chart.tick()
  def tick(score) when score >= @master_base,
    do: %{
      score: score,
      tier: "MASTER",
      rank: nil,
      lp: score - @master_base,
      major: score == @master_base
    }

  def tick(score) when score >= 0 do
    division_index = div(score, @division_lp)

    %{
      score: score,
      tier: Enum.at(@tiers, div(division_index, length(@divisions))),
      rank: Enum.at(@divisions, rem(division_index, length(@divisions))),
      lp: rem(score, @division_lp),
      major: rem(score, @tier_lp) == 0
    }
  end

  defp known_tier?(tier), do: tier in @tiers or tier in @apex_tiers

  # --- Chart -----------------------------------------------------------------

  @doc """
  Chart-Modell einer Queue aus den gespeicherten Aufnahmen (beliebige Reihenfolge, nur
  diese Queue) und den gespeicherten Spielen des Spielers (für Marker).

  Marker liegen im Zeitraum erste … letzte Aufnahme. Patchwechsel kommen aus allen
  übergebenen Spielen, Sieges-/Niederlagenserien (#{@min_streak}+ in Folge, ohne Remakes)
  nur für Solo/Duo aus Spielen der Queue 420 (gespeichert werden nur Solo/Duo-Spiele).
  """
  @spec chart([Snapshot.t()], [PlayerGame.t()], Snapshot.queue()) :: Chart.t()
  def chart(snapshots, games, queue) do
    points =
      snapshots
      |> Enum.filter(&(&1.queue == queue))
      |> Enum.sort_by(& &1.recorded_at, DateTime)
      |> Enum.flat_map(fn snapshot ->
        case score(snapshot) do
          nil -> []
          score -> [%{at: snapshot.recorded_at, score: score, snapshot: snapshot}]
        end
      end)

    build_chart(points, games, queue)
  end

  defp build_chart([], _games, queue), do: %Chart{queue: queue}

  defp build_chart(points, games, queue) do
    first = List.first(points)
    last = List.last(points)
    {y_min, y_max} = y_range(Enum.map(points, & &1.score))

    streaks =
      if queue == :solo_duo,
        do: streak_markers(Enum.filter(games, &(&1.queue_id == 420)), first.at, last.at),
        else: []

    %Chart{
      queue: queue,
      points: points,
      first: first.snapshot,
      current: last.snapshot,
      x_min: first.at,
      x_max: last.at,
      y_min: y_min,
      y_max: y_max,
      ticks: ticks(y_min, y_max),
      delta_lp: last.score - first.score,
      markers:
        Enum.sort_by(patch_markers(games, first.at, last.at) ++ streaks, & &1.at, DateTime),
      enough_data?: length(points) >= 2
    }
  end

  @doc "Wertebereich der y-Achse: auf volle 100 gerundet, etwas Luft, mindestens 100."
  @spec y_range([non_neg_integer()]) :: {non_neg_integer(), non_neg_integer()}
  def y_range(scores) do
    {lo, hi} = Enum.min_max(scores)
    y_min = max(floor_to(lo - 25, @division_lp), 0)
    y_max = max(ceil_to(hi + 25, @division_lp), y_min + @division_lp)
    {y_min, y_max}
  end

  @doc """
  Achsenmarken im Bereich (alle 100 LP). Bei mehr als #{@max_ticks} Marken bleiben nur
  Tier-Grenzen und ab Master jede 500er-Marke.
  """
  @spec ticks(non_neg_integer(), non_neg_integer()) :: [Chart.tick()]
  def ticks(y_min, y_max) do
    all = y_min |> ceil_to(@division_lp) |> Stream.iterate(&(&1 + @division_lp))
    all = all |> Enum.take_while(&(&1 <= y_max)) |> Enum.map(&tick/1)

    if length(all) > @max_ticks,
      do: Enum.filter(all, &(&1.major or (&1.tier == "MASTER" and rem(&1.lp, 500) == 0))),
      else: all
  end

  @doc """
  Patchwechsel im Zeitraum: Marker am Start des ersten Spiels mit neuem Patch
  (Spiele nach Startzeit sortiert, Spiele ohne Patch zählen nicht).
  """
  @spec patch_markers([PlayerGame.t()], DateTime.t(), DateTime.t()) :: [Chart.marker()]
  def patch_markers(games, from, to) do
    games
    |> Enum.filter(&(is_binary(&1.patch) and game_time(&1, :start) != nil))
    |> Enum.sort_by(&game_time(&1, :start), DateTime)
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.filter(fn [previous, game] -> previous.patch != game.patch end)
    |> Enum.map(fn [_previous, game] ->
      %{kind: :patch, at: game_time(game, :start), patch: game.patch}
    end)
    |> Enum.filter(&in_range?(&1.at, from, to))
  end

  @doc """
  Sieges-/Niederlagenserien (mindestens `min` in Folge) unter den Spielen, die im
  Zeitraum endeten. Remakes werden ignoriert. Marker am Ende der Serie.
  """
  @spec streak_markers([PlayerGame.t()], DateTime.t(), DateTime.t(), pos_integer()) ::
          [Chart.marker()]
  def streak_markers(games, from, to, min \\ @min_streak) do
    games
    |> Enum.filter(&(&1.remake != true and is_boolean(&1.win) and game_time(&1, :end) != nil))
    |> Enum.filter(&in_range?(game_time(&1, :end), from, to))
    |> Enum.sort_by(&game_time(&1, :end), DateTime)
    |> Enum.chunk_by(& &1.win)
    |> Enum.filter(&(length(&1) >= min))
    |> Enum.map(fn [first | _] = run ->
      last = List.last(run)

      %{
        kind: if(first.win, do: :win_streak, else: :loss_streak),
        at: game_time(last, :end),
        from: game_time(first, :start) || game_time(first, :end),
        to: game_time(last, :end),
        count: length(run)
      }
    end)
  end

  defp game_time(%PlayerGame{started_at: started_at}, :start), do: started_at

  defp game_time(%PlayerGame{ended_at: ended_at, started_at: started_at}, :end),
    do: ended_at || started_at

  defp in_range?(at, from, to),
    do: DateTime.compare(at, from) != :lt and DateTime.compare(at, to) != :gt

  defp floor_to(value, step) when value < 0, do: -ceil_to(-value, step)
  defp floor_to(value, step), do: div(value, step) * step

  defp ceil_to(value, step) when value < 0, do: -floor_to(-value, step)
  defp ceil_to(value, step), do: div(value + step - 1, step) * step
end
