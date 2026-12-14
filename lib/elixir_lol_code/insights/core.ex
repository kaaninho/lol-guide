defmodule ElixirLolCode.Insights.Core do
  @moduledoc """
  Functional Core für Erkenntnisse aus der eigenen Historie. Nur reine Funktionen.

  Eingabe ist immer eine Liste von `PlayerGame`s EINES Spielers (aus seiner Sicht).
  Remakes werden überall ignoriert. Ausgabe sind `Insights.Row`s (siehe deren Doku).

  VERTRAG (Signaturen, Keys und Sortierung nicht ändern). Implementierung: Insights-Core-Agent.

  Gemeinsame Optionen (`opts`):
  - `min_games` (Default 3): darunter `low_sample: true`
  - `utc_offset_minutes` (Default 0): für Stunde/Wochentag/Sessions
  - `session_gap_minutes` (Default 30): Pause, ab der eine neue Session beginnt

  Sortierung, wenn nicht anders angegeben: `confidence` absteigend, dann `games` absteigend.
  """

  alias ElixirLolCode.Insights.{Report, Row}
  alias ElixirLolCode.Matches.PlayerGame

  @type games :: [PlayerGame.t()]

  @doc "Wilson-Score-Untergrenze (Anteil 0.0..1.0). 0 Spiele → 0.0."
  @spec wilson_lower_bound(non_neg_integer(), non_neg_integer(), float()) :: float()
  def wilson_lower_bound(_wins, _games, _z \\ 1.96), do: raise("not implemented")

  @doc "Alle Auswertungen auf einmal."
  @spec report(games(), keyword()) :: Report.t()
  def report(_games, _opts \\ []), do: raise("not implemented")

  @doc """
  key: champion_name. metrics: kda, avg_kills, avg_deaths, avg_assists, cs_per_min,
  kill_participation, damage_share, vision_per_min.
  """
  @spec champion_pool(games(), keyword()) :: [Row.t()]
  def champion_pool(_games, _opts \\ []), do: raise("not implemented")

  @doc """
  key: {my_champion, opponent_champion} (nur Spiele mit Lane-Gegner).
  metrics: kda, avg_gold_diff_at_15, avg_cs_diff_at_15 (nil wenn keine Timeline-Daten).
  """
  @spec matchups(games(), keyword()) :: [Row.t()]
  def matchups(_games, _opts \\ []), do: raise("not implemented")

  @doc """
  Pick-Helfer: Gegner-Lane-Champion bekannt → welche eigenen Champions?
  Nur Champions mit Spielen gegen genau diesen Gegner; key: my_champion.
  Option `team_position` filtert auf eine Rolle.
  metrics: avg_gold_diff_at_15, overall_win_rate (Winrate des Champs insgesamt).
  """
  @spec pick_suggestions(games(), enemy_champion :: String.t(), keyword()) :: [Row.t()]
  def pick_suggestions(_games, _enemy_champion, _opts \\ []), do: raise("not implemented")

  @doc "key: Champion-Name eines Mitspielers. metrics: %{}."
  @spec synergies(games(), keyword()) :: [Row.t()]
  def synergies(_games, _opts \\ []), do: raise("not implemented")

  @doc """
  Mitspieler, mit denen man mind. 2 Spiele zusammen hatte (wahrscheinlich Duo).
  key: puuid, label: game_name (oder "Unbekannt"). Sortierung: games absteigend.
  """
  @spec duo_partners(games(), keyword()) :: [Row.t()]
  def duo_partners(_games, _opts \\ []), do: raise("not implemented")

  @doc """
  key: :early (< 25 min), :mid (25–35 min), :late (> 35 min). Sortierung: early, mid, late.
  metrics: avg_minutes.
  """
  @spec game_length(games(), keyword()) :: [Row.t()]
  def game_length(_games, _opts \\ []), do: raise("not implemented")

  @doc "key: Stunde 0..23 (lokal per utc_offset_minutes, Spielstart). Sortierung: nach Stunde. Nur Stunden mit Spielen."
  @spec hours(games(), keyword()) :: [Row.t()]
  def hours(_games, _opts \\ []), do: raise("not implemented")

  @doc "key: Wochentag 1..7 (Mo = 1). Sortierung: nach Tag. Nur Tage mit Spielen."
  @spec weekdays(games(), keyword()) :: [Row.t()]
  def weekdays(_games, _opts \\ []), do: raise("not implemented")

  @doc """
  Tilt: Winrate in Abhängigkeit von der Niederlagen-Serie DIREKT davor (innerhalb derselben Session).
  key: 0, 1, 2, 3 (3 = drei oder mehr). Sortierung nach key.
  """
  @spec tilt(games(), keyword()) :: [Row.t()]
  def tilt(_games, _opts \\ []), do: raise("not implemented")

  @doc """
  Winrate nach Position des Spiels in der Session. key: 1, 2, 3, 4, 5 (5 = fünftes oder später).
  Sortierung nach key. metrics: sessions (Anzahl Sessions insgesamt, in jeder Zeile gleich).
  """
  @spec sessions(games(), keyword()) :: [Row.t()]
  def sessions(_games, _opts \\ []), do: raise("not implemented")

  @doc """
  Lane-Phase pro eigenem Champion (nur Spiele mit Timeline-Daten). key: champion_name.
  metrics: avg_gold_diff_at_10, avg_gold_diff_at_15, avg_cs_diff_at_10, avg_cs_diff_at_15,
  avg_xp_diff_at_15, avg_deaths_before_15, lane_lead_rate (Anteil gold_diff_at_15 > 0, Prozent),
  win_rate_when_ahead, win_rate_when_behind (Prozent oder nil).
  """
  @spec lane_phase(games(), keyword()) :: [Row.t()]
  def lane_phase(_games, _opts \\ []), do: raise("not implemented")

  @doc """
  Objectives: erste Zeile key :all (alle Spiele), danach pro Champion (key: champion_name).
  metrics: avg_dragons, avg_barons, avg_heralds, avg_turrets, first_blood_rate (Prozent),
  vision_per_min, kill_participation (Prozent).
  """
  @spec objectives(games(), keyword()) :: [Row.t()]
  def objectives(_games, _opts \\ []), do: raise("not implemented")

  @doc """
  Verlauf pro Patch. key: patch ("16.24"). Sortierung: Patch aufsteigend (numerisch!).
  metrics: kda.
  """
  @spec trend(games(), keyword()) :: [Row.t()]
  def trend(_games, _opts \\ []), do: raise("not implemented")
end
