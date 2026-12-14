defmodule ElixirLolCode.LiveClient.Player do
  @moduledoc """
  Ein Spieler laut Live Client Data API – nur, was im Spiel ohnehin sichtbar ist
  (Champion, Level, Items, Scoreboard).

  - `champion_name`: Anzeigename aus dem Client ("Wukong"), `champion_id`: Data-Dragon-ID
    ("MonkeyKing", aus `rawChampionName`, sonst über die Champion-Namen) oder `nil`
  - `team`: `:order` (blau) | `:chaos` (rot) | `:unknown`
  - `items`: Item-IDs nach Slot sortiert (Slot 6 = Trinket), ein Eintrag pro Slot
  - `position`: Rolle laut Client ("MIDDLE", …) oder `nil` (bei Gegnern oft leer)
  """
  @enforce_keys [:team]
  defstruct [
    :riot_id,
    :game_name,
    :tag_line,
    :champion_name,
    :champion_id,
    :team,
    :position,
    level: 0,
    items: [],
    kills: 0,
    deaths: 0,
    assists: 0,
    creep_score: 0,
    ward_score: 0.0,
    dead?: false,
    bot?: false
  ]

  @type t :: %__MODULE__{
          riot_id: String.t() | nil,
          game_name: String.t() | nil,
          tag_line: String.t() | nil,
          champion_name: String.t() | nil,
          champion_id: String.t() | nil,
          team: :order | :chaos | :unknown,
          position: String.t() | nil,
          level: non_neg_integer(),
          items: [pos_integer()],
          kills: non_neg_integer(),
          deaths: non_neg_integer(),
          assists: non_neg_integer(),
          creep_score: non_neg_integer(),
          ward_score: float(),
          dead?: boolean(),
          bot?: boolean()
        }
end

defmodule ElixirLolCode.LiveClient.Snapshot do
  @moduledoc """
  Momentaufnahme des laufenden Spiels auf DIESEM PC (Live Client Data API).

  - `active_riot_id`: Riot-ID ("Name#TAG") des Spielers am PC (`activePlayer`)
  - `me`: dessen Eintrag aus `allPlayers` (`nil`, falls nicht zuordenbar, z. B. Zuschauer)
  - `current_gold`: aktuelles Gold von `me` (abgerundet), `level`: Level laut `activePlayer`
  - `allies`: eigenes Team OHNE `me`, `enemies`: Gegnerteam (ohne `me` beide leer)
  - `game_time`: Spielzeit in Sekunden
  """
  defstruct [
    :active_riot_id,
    :me,
    :game_mode,
    game_time: 0.0,
    current_gold: 0,
    level: 0,
    allies: [],
    enemies: []
  ]

  @type t :: %__MODULE__{
          active_riot_id: String.t() | nil,
          me: ElixirLolCode.LiveClient.Player.t() | nil,
          game_mode: String.t() | nil,
          game_time: float(),
          current_gold: non_neg_integer(),
          level: non_neg_integer(),
          allies: [ElixirLolCode.LiveClient.Player.t()],
          enemies: [ElixirLolCode.LiveClient.Player.t()]
        }
end
