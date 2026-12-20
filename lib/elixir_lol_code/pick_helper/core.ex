defmodule ElixirLolCode.PickHelper.Core do
  @moduledoc """
  Functional Core des Pick-Helfers: Welcher Champion gegen einen bekannten Lane-Gegner?
  Keine IO – eigene Spiele (`Matches.PlayerGame`) und Meta-Duelle (`Meta.MatchupView`)
  kommen als Argumente. Genutzt vom Pick-Helfer der Erkenntnisse (`PickHelper`) und von den
  Pick-Vorschlägen der Champion-Auswahl (`ChampSelect.Core`).

  ## Kombinierter Score (`pick/1`)

  1. **Matchup** – eigene Bilanz gegen den Gegner (S von N) gemischt mit der Meta-Winrate
     des Duells (Silber/Gold, Patch-Regel von `Meta.Read.Core`), Formel von
     `Meta.Blend.Core` mit k = #{20}:

         matchup = (S · 100 + k · meta) / (N + k)

     Wenige eigene Spiele → die Meta dominiert (0 Spiele = Meta-Wert), viele → die eigenen
     (N = 20 → je zur Hälfte, N = 80 → eigene 80 %). Ohne Meta-Daten zählt für den
     Rang-Wert #{50} % als Ersatz (sonst wären 2 von 2 Siegen „100 %“); angezeigt wird dann
     die reine eigene Bilanz.

  2. **Comfort** – eigene Stärke auf dem Champion in der Rolle (alle Gegner, Sc von Nc)
     gegenüber dem eigenen Rollen-Schnitt `b`, Richtung `b` geschrumpft und klein gewichtet:

         comfort = clamp(w · ((Sc · 100 + kc · b) / (Nc + kc) − b), ±cap)

     mit kc = #{20}, w = #{0.5}, cap = #{4.0} Punkte. Beispiel: b = 50 %, 30 Spiele mit 60 % →
     (1800 + 1000) / 50 = 56 % → +6 · 0,5 = +3 Punkte. Ein Champion mit 3 Spielen bewegt
     den Score dagegen kaum (3 von 3 → +6,5 · 0,5 → +3,3; 2 von 3 → +1,1).

  3. **Score** = matchup + comfort (eine Nachkommastelle).

  ## Listen (`build/1`)

  - „Aus deinem Pool“: alle Champions mit ≥ 1 eigenen Spiel in der Rolle, nach Score
    (bei Gleichstand mehr eigene Spiele zuerst), höchstens #{10}.
  - „Starke Konter“ (`counters/4`): Meta-Duelle gegen den Gegner in der Rolle mit
    ≥ #{50} Meta-Spielen und ≥ #{52.0} % Winrate, die du höchstens #{2}-mal in der Rolle
    gespielt hast; sortiert nach vorsichtiger Meta-Winrate (`(siege · 100 + 20 · 50) /
    (spiele + 20)`), Top #{5}.

  ## Rolle (`role/4`)

  Gewählte Rolle, sonst die häufigste Meta-Rolle des Gegners, sonst die Rolle, in der du am
  häufigsten gegen ihn gespielt hast, sonst deine Hauptrolle.

  Champion-Namen werden ohne Groß-/Kleinschreibung verglichen (Riot „FiddleSticks“ vs.
  Data Dragon „Fiddlesticks“).
  """

  alias ElixirLolCode.Champions.Core, as: ChampionsCore
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Meta.Blend.Core, as: Blend
  alias ElixirLolCode.Meta.MatchupView
  alias ElixirLolCode.PickHelper.{Counter, Pick, Reasons, Result}

  # Ersatz-Meta-Wert für den Rang ohne Meta-Daten (Prozent).
  @prior 50.0
  # Comfort: Schrumpfung in „Spielen“, Gewicht und Deckel (Prozentpunkte).
  @comfort_k 20
  @comfort_weight 0.5
  @comfort_cap 4.0
  # Höchstens so viele Champions in „Aus deinem Pool“.
  @pool_limit 10
  # Konter: Mindest-Meta-Spiele, Mindest-Winrate, höchstens so viele eigene Spiele, Anzahl.
  @counter_min_games 50
  @counter_min_win_rate 52.0
  @counter_max_own_games 2
  @counter_limit 5

  @roles ~w(TOP JUNGLE MIDDLE BOTTOM UTILITY)

  @type games :: [PlayerGame.t()]
  @type win_record :: {wins :: non_neg_integer(), games :: non_neg_integer()}

  @doc "Ersatz-Meta-Wert (Prozent) für den Rang ohne Meta-Daten."
  @spec prior() :: float()
  def prior, do: @prior

  @doc "Konstanten des Comfort-Faktors: `%{k, weight, cap}`."
  @spec comfort_params() :: %{k: pos_integer(), weight: float(), cap: float()}
  def comfort_params, do: %{k: @comfort_k, weight: @comfort_weight, cap: @comfort_cap}

  @doc "Schwellen der Konter-Liste: `%{min_games, min_win_rate, max_own_games, limit}`."
  @spec counter_params() :: %{
          min_games: pos_integer(),
          min_win_rate: float(),
          max_own_games: non_neg_integer(),
          limit: pos_integer()
        }
  def counter_params do
    %{
      min_games: @counter_min_games,
      min_win_rate: @counter_min_win_rate,
      max_own_games: @counter_max_own_games,
      limit: @counter_limit
    }
  end

  # ---------------------------------------------------------------------------
  # Rolle
  # ---------------------------------------------------------------------------

  @doc """
  Rolle für den Pick-Helfer: `{rolle, quelle}` (Quelle siehe `PickHelper.Result`).
  `chosen` = gewählte Rolle (`""`/`nil` = automatisch), `meta_role` = häufigste Meta-Rolle
  des Gegners.
  """
  @spec role(games(), String.t() | nil, String.t() | nil, String.t() | nil) ::
          {String.t() | nil, Result.role_source()}
  def role(_games, _opponent, chosen, _meta_role) when chosen in @roles, do: {chosen, :chosen}
  def role(_games, _opponent, _chosen, meta_role) when meta_role in @roles, do: {meta_role, :meta}

  def role(games, opponent, _chosen, _meta_role) do
    played = playable(games)

    versus =
      if is_binary(opponent),
        do: Enum.filter(played, &same?(&1.opponent_champion_name, opponent)),
        else: []

    cond do
      role = most_frequent_role(versus) -> {role, :matchups}
      role = most_frequent_role(played) -> {role, :main_role}
      true -> {nil, nil}
    end
  end

  defp most_frequent_role(games) do
    games
    |> Enum.map(& &1.team_position)
    |> Enum.filter(&(&1 in @roles))
    |> Enum.frequencies()
    |> Enum.sort_by(fn {role, count} -> {-count, role} end)
    |> case do
      [{role, _} | _] -> role
      [] -> nil
    end
  end

  # ---------------------------------------------------------------------------
  # Score
  # ---------------------------------------------------------------------------

  @doc """
  Kombinierter Score eines Champions gegen `opponent` (Formel siehe Moduldoku). Eingabe:

  - `champion`, `opponent`, `role` (nur durchgereicht)
  - `versus`: eigene Bilanz gegen den Gegner `{siege, spiele}`
  - `champion_record`: eigene Bilanz mit dem Champion in der Rolle `{siege, spiele}`
  - `baseline`: eigene Winrate in der Rolle (Prozent) oder `nil`
  - `meta`: `Meta.MatchupView` des Duells oder `nil`
  """
  @spec pick(%{
          required(:champion) => String.t(),
          required(:opponent) => String.t(),
          optional(:role) => String.t() | nil,
          required(:versus) => win_record(),
          required(:champion_record) => win_record(),
          required(:baseline) => float() | nil,
          required(:meta) => MatchupView.t() | nil
        }) :: Pick.t()
  def pick(%{versus: {wins, games}, champion_record: {c_wins, c_games}} = input) do
    {rate, meta_games, source} = meta_values(input.meta)
    matchup = Blend.win_rate(wins, games, rate, meta_games)
    base = Blend.win_rate(wins, games, rate || @prior, meta_games).value
    comfort = comfort(c_wins, c_games, input.baseline)

    %Pick{
      champion: input.champion,
      opponent: input.opponent,
      role: input[:role],
      own_wins: wins,
      own_games: games,
      meta_win_rate: rate && Float.round(rate, 1),
      meta_games: meta_games,
      meta_source: source,
      matchup: matchup,
      own_weight: matchup.own_weight,
      meta_weight: if(rate, do: Float.round(1.0 - matchup.own_weight, 2), else: 0.0),
      champion_wins: c_wins,
      champion_games: c_games,
      baseline: input.baseline,
      comfort: comfort,
      score: Float.round(base + comfort, 1)
    }
  end

  @doc """
  Comfort-Zuschlag in Prozentpunkten (siehe Moduldoku): eigene Winrate mit dem Champion
  (`wins` von `games`) gegenüber `baseline`, geschrumpft, gewichtet, gedeckelt.
  0.0 ohne Spiele oder ohne `baseline`.
  """
  @spec comfort(non_neg_integer(), non_neg_integer(), float() | nil) :: float()
  def comfort(_wins, 0, _baseline), do: 0.0
  def comfort(_wins, _games, nil), do: 0.0

  def comfort(wins, games, baseline) do
    shrunk = (wins * 100 + @comfort_k * baseline) / (games + @comfort_k)

    (@comfort_weight * (shrunk - baseline))
    |> max(-@comfort_cap)
    |> min(@comfort_cap)
    |> Float.round(1)
  end

  @doc "Eigene Winrate in `role` (Prozent, ohne Remakes) oder `nil` ohne Spiele."
  @spec baseline(games(), String.t() | nil) :: float() | nil
  def baseline(games, role) do
    case games |> playable() |> Enum.filter(&(&1.team_position == role)) do
      [] -> nil
      list -> Float.round(Enum.count(list, & &1.win) / length(list) * 100, 1)
    end
  end

  @doc "Eigene Bilanz `{siege, spiele}` mit `champion` gegen `opponent` (in `role`, `nil` = alle)."
  @spec versus(games(), String.t(), String.t(), String.t() | nil) :: win_record()
  def versus(games, champion, opponent, role \\ nil) do
    games
    |> playable()
    |> Enum.filter(
      &((is_nil(role) or &1.team_position == role) and same?(&1.champion_name, champion) and
          same?(&1.opponent_champion_name, opponent))
    )
    |> record()
  end

  # ---------------------------------------------------------------------------
  # Listen
  # ---------------------------------------------------------------------------

  @doc """
  Pick-Helfer gegen `opponent` in `role`. Eingabe:

  - `games`: eigene Spiele, `opponent`, `role`, `role_source`
  - `meta_matchups`: alle Meta-Duelle gegen `opponent` in `role` (`Meta.matchups_against/2`)
  - `names`: `%{id => Anzeigename}` für die Begründungen (`PickHelper.Reasons`)
  """
  @spec build(%{
          required(:games) => games(),
          required(:opponent) => String.t(),
          required(:role) => String.t() | nil,
          optional(:role_source) => Result.role_source(),
          optional(:meta_matchups) => [MatchupView.t()],
          optional(:names) => Reasons.names()
        }) :: Result.t()
  def build(%{role: nil} = input),
    do: %Result{opponent: input.opponent, role: nil, role_source: nil}

  def build(%{games: games, opponent: opponent, role: role} = input) do
    meta_matchups = Map.get(input, :meta_matchups, [])
    names = Map.get(input, :names, %{})

    %Result{
      opponent: opponent,
      role: role,
      role_source: Map.get(input, :role_source),
      picks: picks(games, opponent, role, meta_matchups, names),
      counters: counters(games, opponent, role, meta_matchups, names),
      meta?: meta_matchups != []
    }
  end

  @doc """
  „Aus deinem Pool“: Champions mit ≥ 1 eigenen Spiel in `role`, bester Score zuerst, je mit
  Begründung (`Reasons.for_pick/3`, Namen aus `names`).
  """
  @spec picks(games(), String.t(), String.t(), [MatchupView.t()], Reasons.names()) :: [Pick.t()]
  def picks(games, opponent, role, meta_matchups, names \\ %{}) do
    in_role = games |> playable() |> Enum.filter(&(&1.team_position == role))
    baseline = baseline(in_role, role)
    meta = Map.new(meta_matchups, &{key(&1.champion), &1})

    in_role
    |> Enum.filter(&is_binary(&1.champion_name))
    |> Enum.group_by(&key(&1.champion_name))
    |> Enum.reject(fn {k, _} -> k == key(opponent) end)
    |> Enum.map(fn {k, [first | _] = list} ->
      %{
        champion: ChampionsCore.canonical_id(names, first.champion_name),
        opponent: opponent,
        role: role,
        versus: list |> Enum.filter(&same?(&1.opponent_champion_name, opponent)) |> record(),
        champion_record: record(list),
        baseline: baseline,
        meta: Map.get(meta, k)
      }
      |> pick()
      |> with_reasons(Reasons.lane(list, first.champion_name, opponent, role), names)
    end)
    |> Enum.sort_by(&{-&1.score, -&1.champion_games, &1.champion})
    |> Enum.take(@pool_limit)
  end

  @doc "Setzt die Begründung eines Pool-Vorschlags (`Reasons.for_pick/3`)."
  @spec with_reasons(Pick.t(), Reasons.lane() | nil, Reasons.names()) :: Pick.t()
  def with_reasons(%Pick{} = pick, lane, names \\ %{}),
    do: %{pick | reasons: Reasons.for_pick(pick, lane, names)}

  @doc """
  „Starke Konter, die du (fast) nie spielst“ (Schwellen siehe Moduldoku): aus den
  Meta-Duellen gegen `opponent` in `role`, beste vorsichtige Meta-Winrate zuerst.
  """
  @spec counters(games(), String.t(), String.t(), [MatchupView.t()], Reasons.names()) ::
          [Counter.t()]
  def counters(games, opponent, role, meta_matchups, names \\ %{}) do
    own =
      games
      |> playable()
      |> Enum.filter(&(&1.team_position == role and is_binary(&1.champion_name)))
      |> Enum.group_by(&key(&1.champion_name))
      |> Map.new(fn {k, list} -> {k, record(list)} end)

    meta_matchups
    |> Enum.filter(
      &(is_number(&1.win_rate) and &1.games >= @counter_min_games and
          &1.win_rate >= @counter_min_win_rate and not same?(&1.champion, opponent))
    )
    |> Enum.map(&counter(&1, opponent, role, Map.get(own, key(&1.champion), {0, 0})))
    |> Enum.filter(&(&1.own_games <= @counter_max_own_games))
    |> Enum.sort_by(&{-&1.score, -&1.meta_games, &1.champion})
    |> Enum.take(@counter_limit)
    |> Enum.map(&%{&1 | champion: ChampionsCore.canonical_id(names, &1.champion)})
    |> Enum.map(&%{&1 | reasons: Reasons.for_counter(&1, names)})
  end

  @doc """
  Ein Meta-Duell (`MatchupView` mit Winrate) als `Counter` gegen `opponent` in `role`, mit
  der eigenen Bilanz `{siege, spiele}` des Champions in der Rolle (ohne Schwellen und ohne
  Begründung).
  """
  @spec counter(MatchupView.t(), String.t(), String.t() | nil, win_record()) :: Counter.t()
  def counter(%MatchupView{} = view, opponent, role, {own_wins, own_games}) do
    %Counter{
      champion: view.champion,
      opponent: opponent,
      role: role,
      meta_win_rate: view.win_rate * 1.0,
      meta_wins: view.wins,
      meta_games: view.games,
      meta_source: view.source,
      own_wins: own_wins,
      own_games: own_games,
      score: Blend.win_rate(view.wins, view.games, @prior, 0).value
    }
  end

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  defp meta_values(%{win_rate: rate, games: games, source: source}) when is_number(rate),
    do: {rate * 1.0, games, source}

  defp meta_values(_view), do: {nil, 0, nil}

  defp record(games), do: {Enum.count(games, & &1.win), length(games)}

  defp playable(games), do: Enum.reject(games, & &1.remake)

  defp key(name) when is_binary(name), do: String.downcase(name)
  defp key(_name), do: nil

  defp same?(a, b) when is_binary(a) and is_binary(b), do: key(a) == key(b)
  defp same?(_a, _b), do: false
end
