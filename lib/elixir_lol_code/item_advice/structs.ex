defmodule ElixirLolCode.ItemAdvice.Hint do
  @moduledoc """
  Situativer Hinweis zum Gegnerteam (regelbasiert, siehe `ItemAdvice.Core`).

  - `kind`: `:anti_heal` | `:armor` | `:magic_resist`
  - `title`: kurze Überschrift, `reason`: Begründung (deutsch)
  - `item_id`: passendes Item für die eigene Champion-Klasse oder `nil`
    (Klasse unbekannt oder Item nicht im Katalog dieser Version)
  """
  @enforce_keys [:kind, :title, :reason]
  defstruct [:kind, :title, :reason, :item_id, :item_name, :item_gold]

  @type t :: %__MODULE__{
          kind: :anti_heal | :armor | :magic_resist,
          title: String.t(),
          reason: String.t(),
          item_id: pos_integer() | nil,
          item_name: String.t() | nil,
          item_gold: non_neg_integer() | nil
        }
end

defmodule ElixirLolCode.ItemAdvice.Purchase do
  @moduledoc "Ein Kauf, den das aktuelle Gold erlaubt (`cost` = Preis unter Anrechnung eigener Komponenten)."
  @enforce_keys [:item_id, :cost]
  defstruct [:item_id, :name, :cost]

  @type t :: %__MODULE__{item_id: pos_integer(), name: String.t() | nil, cost: non_neg_integer()}
end

defmodule ElixirLolCode.ItemAdvice.Advice do
  @moduledoc """
  Empfehlung „Was kaufe ich als Nächstes?“ für den Spieler am PC.

  - `owned_finished`: eigene fertige Items (Slot-Reihenfolge – die Kaufreihenfolge kennt der
    Client nicht)
  - `next_item`: `Insights.Row` (key = Item-ID, label = Name) oder `nil`;
    `alternatives`: bis zu zwei weitere Kandidaten aus derselben Liste
  - `basis`: woher die Empfehlung stammt –
    `:win_rate` (passende eigene Kernpfade, beste vorsichtige Winrate ab `min_games` Spielen),
    `:frequency` (passende Pfade, aber zu wenige Spiele → häufigster nächster Schritt),
    `:relaxed` (kein Pfad mit genau diesem Anfang → Pfade, die alle eigenen Items enthalten),
    `:popular` (häufigstes noch fehlendes fertiges Item mit diesem Champion),
    `:meta` (Meta-Kernpfade Silber/Gold, weil die eigenen Daten dünn sind; Herkunft in
    `meta_source` = `Meta.Source`) oder `:none`
  - `champion_games`: eigene Spiele mit diesem Champion und bekannter Kaufreihenfolge
  - `hints`: höchstens zwei situative Hinweise (pauschal: Anti-Heilung, Rüstung, MR)
  - `situational`: bis zu drei situative Item-Empfehlungen mit Begründung
    (`ItemAdvice.Recommendation`, siehe `ItemAdvice.Situational`), beste zuerst
  - `gold`: aktuelles Gold; `target_cost`: was das empfohlene Item noch kostet (eigene
    Komponenten angerechnet) oder `nil`; `complete_now?`: reicht das Gold dafür;
    `buy_now`: sonst die Komponenten, die das Gold jetzt erlaubt (größte zuerst)
  - `version`: Data-Dragon-Version für Item-Bilder
  - `next_reasons`: Begründung für `next_item` (deutsche Sätze, wichtigster zuerst; siehe
    `ItemAdvice.Core`, Abschnitt „Begründung“), `next_tier`: `:standard` (bewährter Kauf:
    eigene Winrate oder Meta mit genug Spielen), `:tentative` (wenige Daten) oder `nil`
  - `follow_up`: Standard-Item NACH `next_item` (gleiche Auswertung mit `next_item` als
    zusätzlichem eigenen Item) oder `nil` – für den Plan
  - `decision`: die eine Kaufentscheidung „Kauf jetzt“ (`ItemAdvice.BuyNow`, siehe
    `ItemAdvice.Decision`) oder `nil`; `situational` trägt dann die gedeckelten Stufen
  """
  defstruct [
    :champion_id,
    :follow_up,
    :decision,
    :champion_name,
    :next_item,
    :target_cost,
    :version,
    :meta_source,
    :next_tier,
    basis: :none,
    next_reasons: [],
    owned_finished: [],
    alternatives: [],
    champion_games: 0,
    hints: [],
    situational: [],
    gold: 0,
    complete_now?: false,
    buy_now: []
  ]

  @type basis :: :win_rate | :frequency | :relaxed | :popular | :meta | :none

  @type t :: %__MODULE__{
          champion_id: String.t() | nil,
          champion_name: String.t() | nil,
          next_item: ElixirLolCode.Insights.Row.t() | nil,
          target_cost: non_neg_integer() | nil,
          version: String.t() | nil,
          basis: basis(),
          meta_source: ElixirLolCode.Meta.Source.t() | nil,
          next_reasons: [String.t()],
          next_tier: :standard | :tentative | nil,
          follow_up: ElixirLolCode.Insights.Row.t() | nil,
          decision: ElixirLolCode.ItemAdvice.BuyNow.t() | nil,
          owned_finished: [pos_integer()],
          alternatives: [ElixirLolCode.Insights.Row.t()],
          champion_games: non_neg_integer(),
          hints: [ElixirLolCode.ItemAdvice.Hint.t()],
          situational: [ElixirLolCode.ItemAdvice.Recommendation.t()],
          gold: non_neg_integer(),
          complete_now?: boolean(),
          buy_now: [ElixirLolCode.ItemAdvice.Purchase.t()]
        }
end

defmodule ElixirLolCode.ItemAdvice.EnemyThreat do
  @moduledoc """
  Ein Gegner im Bedrohungsprofil (`ItemAdvice.Situational.threats/2`), nur aus Infos, die
  im Spiel per Tab sichtbar sind.

  - `damage`: `:ad` | `:ap` | `:mixed` | `nil` (unbekannt)
  - `classes`: Data-Dragon-Tags ("Assassin", "Tank", …), `tank?` = Haupttag „Tank“
  - `healing`: `:kit` (starke Heilung im Kit), `:items` (Lebensraub/Omnivampir) oder `nil`
  - `hard_cc?`: viel harte Kontrolle im Kit; `burst`: 0.0–1.0
  - `armor`, `magic_resist`, `health`: Summe der Werte seiner Items
  - `strength`: Stärke in Gold-Äquivalent (`EnemyTeam.Core.strength/2`),
    `danger`: Stärke / Gegner-Ø (0.5–2.0; 1.0 ohne Live-Werte)
  """
  defstruct [
    :champion_id,
    :champion_name,
    :damage,
    :healing,
    classes: [],
    tank?: false,
    hard_cc?: false,
    burst: 0.0,
    armor: 0,
    magic_resist: 0,
    health: 0,
    kills: 0,
    deaths: 0,
    assists: 0,
    level: 0,
    strength: 0,
    danger: 1.0
  ]

  @type t :: %__MODULE__{
          champion_id: String.t() | nil,
          champion_name: String.t() | nil,
          damage: :ad | :ap | :mixed | nil,
          healing: :kit | :items | nil,
          classes: [String.t()],
          tank?: boolean(),
          hard_cc?: boolean(),
          burst: float(),
          armor: non_neg_integer(),
          magic_resist: non_neg_integer(),
          health: non_neg_integer(),
          kills: non_neg_integer(),
          deaths: non_neg_integer(),
          assists: non_neg_integer(),
          level: non_neg_integer(),
          strength: non_neg_integer(),
          danger: float()
        }
end

defmodule ElixirLolCode.ItemAdvice.ThreatProfile do
  @moduledoc """
  Bedrohungsprofil des Gegnerteams: Gegner (`EnemyThreat`) und Bedarfe 0.0–1.0 je
  `:anti_heal`, `:armor`, `:magic_resist`, `:armor_pen`, `:magic_pen`, `:anti_tank`,
  `:crowd_control`, `:burst` (Formeln in `ItemAdvice.Situational`).
  """
  defstruct enemies: [], needs: %{}

  @type t :: %__MODULE__{
          enemies: [ElixirLolCode.ItemAdvice.EnemyThreat.t()],
          needs: %{optional(atom()) => float()}
        }
end

defmodule ElixirLolCode.ItemAdvice.Recommendation do
  @moduledoc """
  Situative Item-Empfehlung mit Begründung.

  - `need`: wichtigster Bedarf, den das Item deckt (z. B. `:anti_heal`, `:burst`),
    `also`: weitere gedeckte Bedarfe (nach Beitrag; der erste steht als Zusatz in `reason`)
  - `reason`: Begründung auf Deutsch, `champions`: betroffene Gegner
    (`%{champion_id, champion_name}`, gefährlichster zuerst)
  - `score`: Bewertung (siehe `ItemAdvice.Situational`), `gold`: Gesamtpreis,
    `cost`: Restpreis mit eigenen Komponenten, `complete_now?`: reicht das Gold
  - `need_value`: Stärke des Haupt-Bedarfs im Gegnerteam (0,0–1,0)
  - `tier`: verständliche Stufe (`Situational.tier/2`): `:strong` („Sehr stark empfohlen“),
    `:recommended` („Empfohlen“), `:optional` („Kann man machen“)
  """
  @enforce_keys [:item_id, :need]
  defstruct [
    :item_id,
    :name,
    :need,
    :reason,
    gold: 0,
    cost: 0,
    score: 0.0,
    need_value: 0.0,
    tier: :optional,
    complete_now?: false,
    also: [],
    champions: []
  ]

  @type t :: %__MODULE__{
          item_id: pos_integer(),
          name: String.t() | nil,
          need: atom(),
          also: [atom()],
          reason: String.t() | nil,
          gold: non_neg_integer(),
          cost: non_neg_integer(),
          score: float(),
          need_value: float(),
          tier: tier(),
          complete_now?: boolean(),
          champions: [%{champion_id: String.t(), champion_name: String.t()}]
        }

  @type tier :: :strong | :recommended | :optional
end

defmodule ElixirLolCode.ItemAdvice.PlanStep do
  @moduledoc """
  Ein Schritt im Kaufplan „Plan: A → B → C“ (`ItemAdvice.BuyNow.plan`).
  `source`: `:standard` (eigener bzw. Meta-Kaufpfad) oder `:situational` (gegen dieses Gegnerteam).
  """
  @enforce_keys [:item_id, :source]
  defstruct [:item_id, :name, :source]

  @type t :: %__MODULE__{
          item_id: pos_integer(),
          name: String.t() | nil,
          source: :standard | :situational
        }
end

defmodule ElixirLolCode.ItemAdvice.BuyNow do
  @moduledoc """
  Die EINE Kaufentscheidung „Kauf jetzt“ (`ItemAdvice.Decision.decide/3`).

  - `item_id`, `name`: das Item, das jetzt gebaut wird
  - `source`: `:standard` (Kaufpfad) oder `:situational` (Antwort auf das Gegnerteam)
  - `mode`: warum gerade dieses Item –
    `:standard` (Normalfall, Standard gewinnt),
    `:acute` (akute Lage: situatives Item rückt vor),
    `:thin` (Standard zu unsicher: `:tentative` mit sehr wenigen Spielen),
    `:no_standard` (kein Kaufpfad-Item vorhanden)
  - `tier`: Stufe fürs Badge (`:standard`/`:tentative` bzw. `:strong`/`:recommended`/`:optional`)
  - `reason`: genau ein Begründungssatz (deutsch)
  - `situation`: Fakten der akuten Lage („Warwick hat 7 Kills“, „du bist 4× gestorben“), sonst `[]`
  - `instead_of`: verdrängtes Standard-Item (`%{item_id, name}`) oder `nil`
  - `then`: was danach kommt (`PlanStep`) oder `nil`
  - `plan`: die nächsten 2–3 Käufe (`PlanStep`), erster = dieses Item
  - `gold`, `cost` (Restpreis mit eigenen Komponenten, `nil` = unbekannt), `complete_now?`,
    `parts` (jetzt bezahlbare Teile, größtes zuerst), `purchase_line` (Teilkauf-Satz)
  """
  @enforce_keys [:item_id, :source, :mode]
  defstruct [
    :item_id,
    :name,
    :source,
    :mode,
    :tier,
    :reason,
    :instead_of,
    :then,
    :cost,
    :purchase_line,
    situation: [],
    plan: [],
    gold: 0,
    complete_now?: false,
    parts: []
  ]

  @type mode :: :standard | :acute | :thin | :no_standard

  @type t :: %__MODULE__{
          item_id: pos_integer(),
          name: String.t() | nil,
          source: :standard | :situational,
          mode: mode(),
          tier: atom() | nil,
          reason: String.t() | nil,
          situation: [String.t()],
          instead_of: %{item_id: pos_integer(), name: String.t() | nil} | nil,
          then: ElixirLolCode.ItemAdvice.PlanStep.t() | nil,
          plan: [ElixirLolCode.ItemAdvice.PlanStep.t()],
          gold: non_neg_integer(),
          cost: non_neg_integer() | nil,
          complete_now?: boolean(),
          parts: [ElixirLolCode.ItemAdvice.Purchase.t()],
          purchase_line: String.t() | nil
        }
end
