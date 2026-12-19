defmodule ElixirLolCode.MetaCrawl.Planner do
  @moduledoc """
  Imperative Shell: entscheidet, WAS der Meta-Crawler lädt.

  - `plan/1` füllt die Warteschlange (`CrawlStore`) auf: neue Spieler aus der Rangliste
    (Silber/Gold, `league-v4`), Match-ID-Listen fälliger Spieler (`match-v5`), Spiele
    mit Priorität einreihen (Mid/Top-Spieler und der eigene Champion-Pool bevorzugt,
    ca. die Hälfte breit gestreut). Macht pro Aufruf nur wenige Riot-Anfragen (≤ 5),
    damit der Runner zwischendurch Spiele lädt.
  - `feedback/3` lernt aus einem ausgewerteten Spiel (Rolle/Champion des Quell-Spielers)
    und passt dessen Priorität an.

  Alle Riot-Aufrufe laufen mit Priorität `:background` beim Rate-Limiter (der Aufrufer,
  `MetaCrawl.Runner`, setzt sie im Prozess).

  FUNDAMENT-PLATZHALTER: tut noch nichts.
  """

  alias ElixirLolCode.MetaCrawl.MatchJob

  @typedoc "Was ein ausgewertetes Spiel über einen Teilnehmer verrät."
  @type participant :: %{puuid: String.t(), role: String.t() | nil, champion: String.t()}

  @doc "Füllt die Warteschlange auf. Gibt die Zahl neu eingereihter Spiele zurück."
  @spec plan(now :: DateTime.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def plan(%DateTime{}), do: {:ok, 0}

  @doc "Lernt aus einem ausgewerteten Spiel (Teilnehmer mit Rolle und Champion)."
  @spec feedback(MatchJob.t(), [participant()], now :: DateTime.t()) :: :ok
  def feedback(%MatchJob{}, participants, %DateTime{}) when is_list(participants), do: :ok
end
