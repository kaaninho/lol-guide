defmodule ElixirLolCode.RateLimit.Budget do
  @moduledoc """
  Momentaufnahme des Anfrage-Kontingents für einen Riot-Host (z. B. "europe").

  - `windows`: pro Limit `%{max, window_ms, used, remaining}` (gleitendes Fenster bis jetzt)
  - `hour_capacity`: so viele Anfragen erlauben die Limits höchstens pro Stunde
    (Dev-Key: 100 pro 2 Min → 3000/h)
  - `hour_used`: verbuchte Anfragen in der letzten Stunde (gleitend)
  - `hour_remaining`: `hour_capacity - hour_used`, mindestens 0 (ungefähre Restmenge)
  - `blocked_ms`: verbleibende Sperre nach einem HTTP 429 (0 = keine)
  - `background_share`: Anteil jedes Limits, den der Hintergrund-Sync nutzen darf
  """

  @enforce_keys [:key]
  defstruct key: nil,
            windows: [],
            hour_capacity: 0,
            hour_used: 0,
            hour_remaining: 0,
            blocked_ms: 0,
            background_share: 1.0

  @type window :: %{
          max: pos_integer(),
          window_ms: pos_integer(),
          used: non_neg_integer(),
          remaining: non_neg_integer()
        }

  @type t :: %__MODULE__{
          key: term(),
          windows: [window()],
          hour_capacity: non_neg_integer(),
          hour_used: non_neg_integer(),
          hour_remaining: non_neg_integer(),
          blocked_ms: non_neg_integer(),
          background_share: float()
        }
end
