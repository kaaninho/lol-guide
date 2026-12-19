defmodule ElixirLolCode.PatchDiff.Side do
  @moduledoc """
  Kennzahlen eines Champions (in einer Rolle) bzw. eines Lane-Duells in EINEM Patch
  (Silber + Gold zusammen).

  - `win_rate`, `pick_rate`: Prozent (0.0..100.0, eine Nachkommastelle); `pick_rate` und
    `kda` nur beim Champion (bei Duellen `nil`).
  - `interval`: 95-%-Wilson-Intervall der Winrate in Prozent `{unten, oben}`.
  """
  defstruct games: 0, wins: 0, win_rate: nil, interval: nil, pick_rate: nil, kda: nil

  @type t :: %__MODULE__{
          games: non_neg_integer(),
          wins: non_neg_integer(),
          win_rate: float() | nil,
          interval: {float(), float()} | nil,
          pick_rate: float() | nil,
          kda: float() | nil
        }
end

defmodule ElixirLolCode.PatchDiff.BuildPick do
  @moduledoc """
  Häufigste Wahl einer Build-Art in einem Patch. `key` im Format von `Meta.BuildRow`
  (Kern: Liste von 3 Item-IDs, erstes Item/Keystone: ID); `share` = Anteil an allen Spielen
  dieser Build-Art im Patch (Prozent), `total` = diese Spiele.
  """
  @enforce_keys [:key]
  defstruct [:key, :win_rate, :share, games: 0, wins: 0, total: 0]

  @type t :: %__MODULE__{
          key: term(),
          games: non_neg_integer(),
          wins: non_neg_integer(),
          win_rate: float() | nil,
          share: float() | nil,
          total: non_neg_integer()
        }
end

defmodule ElixirLolCode.PatchDiff.BuildShift do
  @moduledoc """
  Top-Wahl einer Build-Art (`:core`, `:first_item`, `:keystone`) im aktuellen vs. vorigen
  Patch. `enough?`: beide Patches haben genug Spiele dieser Art; `changed?`: dann ist die
  Top-Wahl eine andere („neu beliebt“). Im neuen Patch: Anteil/Winrate der alten Top-Wahl
  in `previous_now` (falls noch gespielt).
  """
  @enforce_keys [:kind]
  defstruct [:kind, :current, :previous, :previous_now, enough?: false, changed?: false]

  @type t :: %__MODULE__{
          kind: :core | :first_item | :keystone,
          current: ElixirLolCode.PatchDiff.BuildPick.t() | nil,
          previous: ElixirLolCode.PatchDiff.BuildPick.t() | nil,
          previous_now: ElixirLolCode.PatchDiff.BuildPick.t() | nil,
          enough?: boolean(),
          changed?: boolean()
        }
end

defmodule ElixirLolCode.PatchDiff.MatchupShift do
  @moduledoc """
  Lane-Duell gegen `opponent` im aktuellen vs. vorigen Patch. `delta` = Winrate-Differenz
  in Prozentpunkten (aktuell − vorher), `significant?` nach `PatchDiff.Core.significant?/4`.
  """
  @enforce_keys [:opponent, :current, :previous, :delta]
  defstruct [:opponent, :current, :previous, :delta, significant?: false]

  @type t :: %__MODULE__{
          opponent: String.t(),
          current: ElixirLolCode.PatchDiff.Side.t(),
          previous: ElixirLolCode.PatchDiff.Side.t(),
          delta: float(),
          significant?: boolean()
        }
end

defmodule ElixirLolCode.PatchDiff.ChampionDiff do
  @moduledoc """
  „Was der Patch geändert hat“ für einen Champion in einer Rolle.

  - `status`: `:ok` (beide Patches vorhanden), `:only_one_patch` (es gibt noch keinen
    Vorpatch mit Daten), `:missing_previous` (Vorpatch existiert, aber ohne Spiele dieses
    Champions), `:missing_current` (umgekehrt).
  - `trend`: `:up` / `:down` (Winrate-Änderung signifikant), `:steady` (im Rauschen),
    `:too_few` (zu wenige Spiele in mindestens einem Patch).
  - `*_delta`: aktuell − vorher (Prozentpunkte bzw. KDA), `nil` wenn eine Seite fehlt.
  - `matchups`: bis zu 3 Duelle mit der stärksten Veränderung (Mindestspielzahl je Patch).
  """
  @enforce_keys [:champion, :role, :status]
  defstruct [
    :champion,
    :role,
    :status,
    :current_patch,
    :previous_patch,
    :current,
    :previous,
    :win_rate_delta,
    :pick_rate_delta,
    :kda_delta,
    trend: :too_few,
    builds: [],
    matchups: []
  ]

  @type status :: :ok | :only_one_patch | :missing_previous | :missing_current
  @type trend :: :up | :down | :steady | :too_few

  @type t :: %__MODULE__{
          champion: String.t(),
          role: String.t(),
          status: status(),
          current_patch: String.t() | nil,
          previous_patch: String.t() | nil,
          current: ElixirLolCode.PatchDiff.Side.t() | nil,
          previous: ElixirLolCode.PatchDiff.Side.t() | nil,
          win_rate_delta: float() | nil,
          pick_rate_delta: float() | nil,
          kda_delta: float() | nil,
          trend: trend(),
          builds: [ElixirLolCode.PatchDiff.BuildShift.t()],
          matchups: [ElixirLolCode.PatchDiff.MatchupShift.t()]
        }
end

defmodule ElixirLolCode.PatchDiff.Overview do
  @moduledoc """
  Patch-Vergleich für die Champions eines Spielers (Kachel der Übersicht).
  `new_patch?`: der aktuelle Patch hat noch wenige gezählte Spiele (`current_games`).
  `names`: Anzeigenamen der Champions (Data Dragon), von der Shell gefüllt.
  """
  defstruct [
    :current_patch,
    :previous_patch,
    current_games: 0,
    new_patch?: false,
    champions: [],
    names: %{}
  ]

  @type t :: %__MODULE__{
          current_patch: String.t() | nil,
          previous_patch: String.t() | nil,
          current_games: non_neg_integer(),
          new_patch?: boolean(),
          champions: [ElixirLolCode.PatchDiff.ChampionDiff.t()],
          names: %{optional(String.t()) => String.t()}
        }
end
