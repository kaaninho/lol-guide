defmodule ElixirLolCode.PostGame.Basis do
  @moduledoc """
  Herkunft eines Vergleichswerts in der Spielauswertung (`PostGame.Core`).

  - `kind`: `:meta_matchup` (Silber/Gold, derselbe Champion in derselben Rolle gegen denselben
    Lane-Gegner), `:meta_champion` (Silber/Gold, Champion in der Rolle gegen alle),
    `:own_matchup` (eigene frühere Spiele mit dem Champion gegen diesen Gegner),
    `:own_champion` (eigene frühere Spiele mit dem Champion in der Rolle)
  - `games`: Anzahl Spiele, aus denen der Vergleichswert stammt
  - `text`: Anzeige der Herkunft, z. B. „Meta Silber/Gold · Patch 16.24 · 230 Spiele“ oder
    „deine letzten 12 Spiele mit Ahri“
  - `subject`: Bezug ohne Artikel für Hinweistexte, z. B. „Meta-Schnitt in diesem Matchup“
  """
  @enforce_keys [:kind, :games, :text, :subject]
  defstruct [:kind, :games, :text, :subject]

  @type kind :: :meta_matchup | :meta_champion | :own_matchup | :own_champion

  @type t :: %__MODULE__{
          kind: kind(),
          games: non_neg_integer(),
          text: String.t(),
          subject: String.t()
        }
end

defmodule ElixirLolCode.PostGame.Comparison do
  @moduledoc """
  Eine Vergleichszeile der Spielauswertung: eigener Wert gegen Vergleichswert.

  - `key`: z. B. `:gold_diff_10`, `:cs_10`, `:deaths_before_15`, `:kda`
  - `label`: Anzeigename („Goldvorsprung bei 10 Min.“)
  - `value`/`reference`: eigener Wert und Vergleichswert (Schnitt), `delta = value - reference`
  - `higher_better?`: ob ein höherer Wert besser ist (Tode: nein)
  - `signed?`: Wert ist ein Vorsprung „ich minus Lane-Gegner“ (Anzeige mit Vorzeichen)
  - `verdict`: `:good`/`:bad`, wenn die Abweichung in die gute/schlechte Richtung mindestens
    die Schwelle des Werts erreicht (`PostGame.Core.thresholds/0`), sonst `:neutral`
  - `score`: Abweichung in Vielfachen der Schwelle (≥ 1.0 = auffällig), für die Priorisierung
  - `decimals`: Nachkommastellen für die Anzeige
  - `basis`: Herkunft (`PostGame.Basis`)
  """
  @enforce_keys [:key, :label, :value, :reference, :basis]
  defstruct [
    :key,
    :label,
    :value,
    :reference,
    :delta,
    :basis,
    higher_better?: true,
    signed?: false,
    verdict: :neutral,
    score: 0.0,
    decimals: 0
  ]

  @type t :: %__MODULE__{
          key: atom(),
          label: String.t(),
          value: number(),
          reference: float(),
          delta: float(),
          basis: ElixirLolCode.PostGame.Basis.t(),
          higher_better?: boolean(),
          signed?: boolean(),
          verdict: :good | :bad | :neutral,
          score: float(),
          decimals: non_neg_integer()
        }
end

defmodule ElixirLolCode.PostGame.BuildComparison do
  @moduledoc """
  Eigener Build gegen die häufigste Meta-Wahl (Silber/Gold) – `core` und `keystone` sind je
  `nil`, wenn eine Seite fehlt oder die Meta-Daten zu dünn sind.

  Je Eintrag: `own`/`own_label` (eigene Wahl; Kern = bis zu 3 fertige Items in
  Kaufreihenfolge), `meta`/`meta_label`, `games`, `win_rate` (Prozent) und `share`
  (Anteil in Prozent) der Meta-Wahl, `matches?` (Kern: gleiche Items, Reihenfolge egal; bei
  weniger als 3 eigenen Items gegen die ersten Meta-Items) und `vs_opponent?` (Meta-Wahl aus
  Spielen gegen genau diesen Lane-Gegner). `source`: Herkunftstext.
  """
  defstruct [:core, :keystone, :source]

  @type entry :: %{
          own: term(),
          own_label: String.t(),
          meta: term(),
          meta_label: String.t(),
          games: non_neg_integer(),
          win_rate: float() | nil,
          share: float() | nil,
          matches?: boolean(),
          vs_opponent?: boolean()
        }

  @type t :: %__MODULE__{
          core: entry() | nil,
          keystone: entry() | nil,
          source: String.t() | nil
        }
end

defmodule ElixirLolCode.PostGame.Hint do
  @moduledoc """
  Ein Hinweis der Spielauswertung. `kind`: `:improve` (Verbesserungspunkt), `:build`
  (Build weicht von der Meta ab) oder `:strength` (deutlich besser als der Schnitt).
  `key`: Vergleichszeile (`Comparison.key`) bzw. `:core`/`:keystone`; `score` wie in
  `PostGame.Comparison` (Priorität, größer = wichtiger).
  """
  @enforce_keys [:kind, :key, :text]
  defstruct [:kind, :key, :text, score: 0.0]

  @type t :: %__MODULE__{
          kind: :improve | :build | :strength,
          key: atom(),
          text: String.t(),
          score: float()
        }
end

defmodule ElixirLolCode.PostGame.Review do
  @moduledoc """
  Auswertung EINES Spiels (`PostGame.Core.review/2`).

  Kopf: `match_id`, `champion`/`opponent` (Data-Dragon-IDs, Gegner `nil` ohne Lane-Gegner),
  `champion_name`/`opponent_name` (Anzeigenamen), `role`, `win`, `remake`, K/D/A, `cs`,
  `duration_seconds`, `ended_at`, `patch`, `version` (Data Dragon für Bilder).

  - `status`: `:ok`, `:remake` (keine Auswertung) oder `:no_timeline` (ohne Timeline bzw.
    Lane-Gegner: keine Werte bei 10/15 Min., nur Gesamtwerte)
  - `comparisons`: Vergleichszeilen mit Vergleichswert (Zeilen ohne ausreichende
    Vergleichsdaten fehlen)
  - `build`: `PostGame.BuildComparison` oder `nil`
  - `hints`: 0–3 Hinweise, wichtigster zuerst
  - `thin?`: `true`, wenn es (außer bei Remakes) keine einzige Vergleichszeile gibt –
    „zu wenige Vergleichsdaten“
  """
  @enforce_keys [:match_id]
  defstruct [
    :match_id,
    :champion,
    :champion_name,
    :opponent,
    :opponent_name,
    :role,
    :ended_at,
    :duration_seconds,
    :patch,
    :version,
    win: false,
    remake: false,
    kills: 0,
    deaths: 0,
    assists: 0,
    cs: 0,
    status: :ok,
    comparisons: [],
    build: nil,
    hints: [],
    thin?: false
  ]

  @type t :: %__MODULE__{
          match_id: String.t(),
          champion: String.t() | nil,
          champion_name: String.t() | nil,
          opponent: String.t() | nil,
          opponent_name: String.t() | nil,
          role: String.t() | nil,
          ended_at: DateTime.t() | nil,
          duration_seconds: non_neg_integer() | nil,
          patch: String.t() | nil,
          version: String.t(),
          win: boolean(),
          remake: boolean(),
          kills: non_neg_integer(),
          deaths: non_neg_integer(),
          assists: non_neg_integer(),
          cs: non_neg_integer(),
          status: :ok | :remake | :no_timeline,
          comparisons: [ElixirLolCode.PostGame.Comparison.t()],
          build: ElixirLolCode.PostGame.BuildComparison.t() | nil,
          hints: [ElixirLolCode.PostGame.Hint.t()],
          thin?: boolean()
        }
end
