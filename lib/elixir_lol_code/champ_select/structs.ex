defmodule ElixirLolCode.ChampSelect.Session do
  @moduledoc """
  Champion-Auswahl aus Sicht des lokalen Spielers (`ChampSelect.Core.session/2`).

  Champions sind Data-Dragon-IDs (`"Ahri"`); unbekannte numerische IDs fallen weg.
  Namen von Mit- und Gegenspielern werden bewusst NICHT übernommen.

  - `phase`: `:planning | :ban_pick | :finalization | :other`
  - `role`: zugewiesene Position als `teamPosition` (`"MIDDLE"` …) oder `nil` (z. B. Blind Pick)
  - `my_champion`: gewählter bzw. gehoverter Champion, `locked?`: Pick abgeschlossen
  - `my_action`: `:ban | :pick`, wenn der Spieler gerade dran ist, sonst `nil`
  - `allies`: Mitspieler ohne den Spieler – `%{champion, intent, role}` (`intent` = Hover)
  - `enemies`: gepickte Gegner-Champions `%{champion, role}` (`role` meist `nil`)
  - `bans`: alle gebannten Champions (beide Teams)
  - `my_ban`: eigener abgeschlossener Bann oder `nil` (kein/leerer Bann)
  """
  defstruct [
    :role,
    :my_champion,
    :my_action,
    :my_ban,
    phase: :other,
    locked?: false,
    allies: [],
    enemies: [],
    bans: []
  ]

  @type ally :: %{champion: String.t() | nil, intent: String.t() | nil, role: String.t() | nil}
  @type enemy :: %{champion: String.t(), role: String.t() | nil}

  @type t :: %__MODULE__{
          phase: :planning | :ban_pick | :finalization | :other,
          role: String.t() | nil,
          my_champion: String.t() | nil,
          locked?: boolean(),
          my_action: :ban | :pick | nil,
          my_ban: String.t() | nil,
          allies: [ally()],
          enemies: [enemy()],
          bans: [String.t()]
        }
end

defmodule ElixirLolCode.ChampSelect.DraftBonus do
  @moduledoc """
  Zu-/Abschlag eines Pick-Vorschlags aus der Draft-Lage (`ChampSelect.Draft.bonus/2`).

  - `points`: Summe in Prozentpunkten, gedeckelt (`capped?` = der Deckel hat gegriffen)
  - `raw`: ungedeckelte Summe
  - `reasons`: je Regel `%{kind, points, text}`, größter Betrag zuerst; `text` endet mit
    den Punkten, z. B. „Dein Team hat bisher nur AD-Schaden – Lux bringt Magieschaden (+3)“
  """
  defstruct points: 0, raw: 0, capped?: false, reasons: []

  @type reason :: %{kind: atom(), points: integer(), text: String.t()}

  @type t :: %__MODULE__{
          points: integer(),
          raw: integer(),
          capped?: boolean(),
          reasons: [reason()]
        }
end

defmodule ElixirLolCode.ChampSelect.Suggestion do
  @moduledoc """
  Ein Pick- oder Ban-Vorschlag (`ChampSelect.Core.picks/1`, `bans/1`).

  - `champion`: Data-Dragon-ID des vorgeschlagenen Champions
  - `win_rate`: `Meta.Blended` – eigene Bilanz gemischt mit der Meta (Prozent; bei Bans
    die Winrate des SPIELERS gegen diesen Champion)
  - `basis`: `:matchup` (gegen `opponent`) oder `:champion` (allgemein in der Rolle)
  - `meta_source`: `Meta.Source` des Meta-Werts oder `nil` ohne Meta-Daten
  - `pool_games`: eigene Spiele mit dem Champion in der Rolle (nur Picks, sonst 0)
  - `score`: Rang-Wert, absteigend sortiert – Picks: Pick-Score inkl. `draft`-Zuschlag;
    Bans: Bann-Wert (Bedrohung × Häufigkeit), siehe `ChampSelect.Core`
  - `reason`: kurze Begründung auf Deutsch
  - `draft`: Zu-/Abschlag aus der Draft-Lage (`ChampSelect.Draft`, nur Picks)
  - `frequency`: nur Bans – geschätzte Chance in Prozent, dass er dein Lane-Gegner ist
    (eigener Anteil, Richtung halbe Meta-Pickrate geschrumpft)
  - `own_share`: nur Bans – Anteil deiner Spiele in der Rolle mit ihm als Lane-Gegner (Prozent)
  - `meta_pick_rate`: nur Bans – Meta-Pickrate in der Rolle (Prozent) oder `nil`
  """
  @enforce_keys [:champion, :win_rate, :basis]
  defstruct [
    :champion,
    :win_rate,
    :basis,
    :opponent,
    :meta_source,
    :score,
    :reason,
    :frequency,
    :own_share,
    :meta_pick_rate,
    pool_games: 0,
    draft: %ElixirLolCode.ChampSelect.DraftBonus{}
  ]

  @type t :: %__MODULE__{
          champion: String.t(),
          win_rate: ElixirLolCode.Meta.Blended.t(),
          basis: :matchup | :champion,
          opponent: String.t() | nil,
          meta_source: ElixirLolCode.Meta.Source.t() | nil,
          pool_games: non_neg_integer(),
          score: float(),
          reason: String.t(),
          draft: ElixirLolCode.ChampSelect.DraftBonus.t(),
          frequency: float() | nil,
          own_share: float() | nil,
          meta_pick_rate: float() | nil
        }
end

defmodule ElixirLolCode.ChampSelect.Advice do
  @moduledoc """
  Hilfe für eine Champion-Auswahl (`ChampSelect.suggestions/2`).

  - `role`/`role_source`: Rolle und Herkunft (`:assigned` aus der Session, `:main_role` =
    Hauptrolle aus den eigenen Spielen, `nil` unbekannt)
  - `opponent`/`opponent_basis`: Lane-Gegner, falls schon gepickt (`:position` laut Session,
    `:meta_role` = einziger Gegner, dessen Meta-Hauptrolle die eigene Rolle ist)
  - `picks`, `bans`: Vorschläge, beste zuerst
  - `counters`: starke Meta-Konter gegen den Lane-Gegner, die nicht in deinem Pool sind
    (`PickHelper.Counter`, Begründung inkl. Draft-Lage), beste zuerst; `[]` ohne Lane-Gegner
  - `names`: `%{id => Anzeigename}` für die Anzeige
  - `blind`: Blind-Pick-Hilfe (`PickHelper.Blind.Result`: Gegner-Vorhersage, sicherste
    Picks, Bewertung des eigenen Hovers), solange kein Lane-Gegner bekannt ist; sonst `nil`
  """
  defstruct [
    :role,
    :role_source,
    :opponent,
    :opponent_basis,
    :blind,
    picks: [],
    bans: [],
    counters: [],
    names: %{}
  ]

  @type t :: %__MODULE__{
          role: String.t() | nil,
          role_source: :assigned | :main_role | nil,
          opponent: String.t() | nil,
          opponent_basis: :position | :meta_role | nil,
          picks: [ElixirLolCode.ChampSelect.Suggestion.t()],
          bans: [ElixirLolCode.ChampSelect.Suggestion.t()],
          counters: [ElixirLolCode.PickHelper.Counter.t()],
          names: %{optional(String.t()) => String.t()},
          blind: ElixirLolCode.PickHelper.Blind.Result.t() | nil
        }
end
