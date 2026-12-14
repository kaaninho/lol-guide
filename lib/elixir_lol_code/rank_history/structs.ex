defmodule ElixirLolCode.RankHistory.Snapshot do
  @moduledoc """
  Momentaufnahme eines Ranglisten-Eintrags (Solo/Duo oder Flex) zu einem Zeitpunkt.

  Riot liefert keine historischen LP – der Verlauf entsteht nur aus diesen Aufnahmen.
  Gespeichert wird eine neue Aufnahme nur, wenn sie sich von der letzten desselben
  Spielers und derselben Queue unterscheidet (`RankHistory.Core.changed?/2`).
  """
  @enforce_keys [:puuid, :queue, :tier, :recorded_at]
  defstruct [:puuid, :queue, :tier, :rank, :recorded_at, league_points: 0, wins: 0, losses: 0]

  @type queue :: :solo_duo | :flex
  @type t :: %__MODULE__{
          puuid: String.t(),
          queue: queue(),
          tier: String.t(),
          rank: String.t() | nil,
          league_points: non_neg_integer(),
          wins: non_neg_integer(),
          losses: non_neg_integer(),
          recorded_at: DateTime.t()
        }
end

defmodule ElixirLolCode.RankHistory.Chart do
  @moduledoc """
  Darstellungsunabhängiges Modell des Rangverlaufs einer Queue (`RankHistory.Core.chart/3`).

    * `points` – eine Aufnahme pro Punkt, aufsteigend nach Zeit, `score` auf der
      durchgehenden LP-Skala (`RankHistory.Core.score/1`)
    * `markers` – Patchwechsel (`:patch`) und Serien (`:win_streak`/`:loss_streak`)
    * `ticks` – Achsenmarken (Divisions-/Tier-Grenzen) im Bereich `y_min..y_max`
    * `x_min`/`x_max` – Zeitbereich (erste bis letzte Aufnahme)
    * `current`/`delta_lp` – letzte Aufnahme und LP-Differenz seit der ersten
    * `enough_data?` – mindestens zwei Punkte (sonst Leerzustand)
  """
  alias ElixirLolCode.RankHistory.Snapshot

  @enforce_keys [:queue]
  defstruct [
    :queue,
    :current,
    :first,
    :x_min,
    :x_max,
    points: [],
    markers: [],
    ticks: [],
    y_min: 0,
    y_max: 100,
    delta_lp: 0,
    enough_data?: false
  ]

  @type point :: %{at: DateTime.t(), score: non_neg_integer(), snapshot: Snapshot.t()}
  @type marker ::
          %{kind: :patch, at: DateTime.t(), patch: String.t()}
          | %{
              kind: :win_streak | :loss_streak,
              at: DateTime.t(),
              from: DateTime.t(),
              to: DateTime.t(),
              count: pos_integer()
            }
  @type tick :: %{
          score: non_neg_integer(),
          tier: String.t(),
          rank: String.t() | nil,
          lp: non_neg_integer(),
          major: boolean()
        }

  @type t :: %__MODULE__{
          queue: Snapshot.queue(),
          current: Snapshot.t() | nil,
          first: Snapshot.t() | nil,
          x_min: DateTime.t() | nil,
          x_max: DateTime.t() | nil,
          points: [point()],
          markers: [marker()],
          ticks: [tick()],
          y_min: non_neg_integer(),
          y_max: non_neg_integer(),
          delta_lp: integer(),
          enough_data?: boolean()
        }
end
