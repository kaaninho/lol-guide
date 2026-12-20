defmodule ElixirLolCode.ChampSelect.Core do
  @moduledoc """
  Functional Core der Champion-Auswahl-Hilfe: Session der lokalen League-Client-API parsen
  und Pick-/Ban-Vorschläge ranken. Keine IO – Spiele, Meta-Werte und Champion-Zuordnung
  kommen als Argumente.

  ## Rolle

  Zugewiesene Position aus der Session (`assignedPosition`), sonst die Hauptrolle aus den
  eigenen Spielen (häufigste `teamPosition`).

  ## Lane-Gegner

  Die Gegner-Positionen sind in Ranked meist leer. Lane-Gegner ist darum (1) der Gegner mit
  derselben Position laut Session, sonst (2) der EINZIGE gepickte Gegner, dessen
  meistgespielte Meta-Rolle die eigene Rolle ist; sonst unbekannt.

  ## Picks

  Kandidaten: die 6 meistgespielten eigenen Champions in der Rolle (ohne Remakes), ohne
  gebannte und von anderen gepickte/gehoverte. Je Kandidat eine gemischte Winrate
  (`Meta.Blend.Core.win_rate/4`, k = 20):

  - Lane-Gegner bekannt und eigene Spiele gegen ihn oder Meta-Matchup vorhanden →
    eigene Bilanz gegen den Gegner (in der Rolle) gemischt mit der Meta-Winrate des Duells
    (`:matchup`). Rang-Wert `score` = kombinierter Score des Pick-Helfers
    (`PickHelper.Core.pick/1`: Mischung + kleiner Comfort-Zuschlag für die eigene Stärke
    auf dem Champion), damit Erkenntnisse und Champion-Auswahl gleich ranken. Begründung =
    die ersten 2 Sätze von `PickHelper.Reasons.for_pick/3` (inkl. Lane-Phase im Matchup).
  - sonst eigene Bilanz mit dem Champion in der Rolle gemischt mit seiner Meta-Winrate
    in der Rolle (`:champion`); `score` = dieselbe Mischung.

  Ohne Meta-Daten zählt für den Rang-Wert 50 % als Meta-Ersatz (sonst wären 2 von 2 Siegen
  „100 %“). Dazu kommt der kleine, gedeckelte Zu-/Abschlag aus der Draft-Lage (eigenes Team,
  sichtbare Gegner; `ChampSelect.Draft`, Feld `draft`). Absteigend; bei Gleichstand mehr
  eigene Spiele zuerst.

  ## Bans

  Kandidaten (`ban_candidates/3`): eigene Lane-Gegner in der Rolle (ab 1 Spiel, bis zu 12,
  häufigste zuerst) plus die 10 Champions mit der höchsten Meta-Pickrate (Silber/Gold) in
  der Rolle. Ausgeschlossen: gebannte, gepickte, von Mitspielern gehoverte und der eigene
  Champion. Je Kandidat:

  - **Bedrohung** = 50 − w, mit w = eigene Bilanz gegen ihn (in der Rolle) gemischt mit der
    Meta-Winrate „Referenz-Champion gegen ihn“ wie beim Pick-Score (k = 20, ohne Meta 50 %
    als Ersatz). Referenz = der eigene (gehoverte/gewählte) Champion, sonst die drei
    meistgespielten der Rolle (nach Meta-Spielen gewichtet).
  - **Häufigkeit** f (Prozent) = Chance, dass er dein Lane-Gegner ist: eigener Anteil
    (n Spiele gegen ihn von N in der Rolle), Richtung halbe Meta-Pickrate p geschrumpft –
    `f = (n · 100 + 20 · p/2) / (N + 20)`. Halbe Pickrate, weil die Pickrate beide Teams
    zählt. Ganz ohne Meta-Pickraten der reine eigene Anteil `n / N`.
  - **Bann-Wert** = Bedrohung × f / 100 = erwartete Prozentpunkte Winrate, die der Bann je
    Spiel bringt (gegen einen 50-%-Ersatzgegner).

  Nur Kandidaten mit Bedrohung > 0 und f > 0; höchster Bann-Wert zuerst, Top 3.
  """

  alias ElixirLolCode.ChampSelect.{Draft, Session, Suggestion}
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Meta.{MatchupView, Source}
  alias ElixirLolCode.Meta.Blend.Core, as: Blend
  alias ElixirLolCode.PickHelper.Core, as: PickScore
  alias ElixirLolCode.PickHelper.Reasons

  @pool_size 6
  # Bans: eigene Lane-Gegner ab so vielen Spielen, höchstens so viele; dazu die Meta-Top der
  # Rolle nach Pickrate; Referenz-Champions; Schrumpfung der Häufigkeit; Anzahl Vorschläge.
  @min_ban_games 1
  @ban_candidates 12
  @ban_meta_candidates 10
  @ban_reference 3
  @frequency_k 20
  @ban_limit 3

  @role_labels %{
    "TOP" => "Top",
    "JUNGLE" => "Jungle",
    "MIDDLE" => "Mid",
    "BOTTOM" => "Bot",
    "UTILITY" => "Support"
  }
  @prior 50.0
  # So viele Sätze der Pick-Helfer-Begründung zeigt ein Matchup-Vorschlag.
  @reason_sentences 2
  # So viele „Starke Konter“ zeigt die Champion-Auswahl.
  @counter_limit 3

  @positions %{
    "top" => "TOP",
    "jungle" => "JUNGLE",
    "middle" => "MIDDLE",
    "bottom" => "BOTTOM",
    "utility" => "UTILITY"
  }

  @phases %{"PLANNING" => :planning, "BAN_PICK" => :ban_pick, "FINALIZATION" => :finalization}

  @type ids_by_key :: %{optional(String.t()) => String.t()}
  @type names :: %{optional(String.t()) => String.t()}

  # ---------------------------------------------------------------------------
  # Session
  # ---------------------------------------------------------------------------

  @doc """
  Rohe Session (`GET /lol-champ-select/v1/session`) → `Session`. `ids_by_key` ordnet
  numerische Champion-IDs Data-Dragon-IDs zu (`%{"103" => "Ahri"}`); unbekannte fallen weg.
  """
  @spec session(term(), ids_by_key()) :: {:ok, Session.t()} | {:error, :invalid_session}
  def session(%{"localPlayerCellId" => cell, "myTeam" => my_team} = raw, ids_by_key)
      when is_integer(cell) and is_list(my_team) do
    case Enum.find(my_team, &(is_map(&1) and &1["cellId"] == cell)) do
      nil -> {:error, :invalid_session}
      me -> {:ok, build_session(raw, cell, me, ids_by_key)}
    end
  end

  def session(_raw, _ids_by_key), do: {:error, :invalid_session}

  defp build_session(raw, cell, me, ids) do
    actions =
      raw |> Map.get("actions", []) |> List.wrap() |> List.flatten() |> Enum.filter(&is_map/1)

    my_team = Enum.filter(raw["myTeam"], &is_map/1)
    their_team = raw |> Map.get("theirTeam", []) |> List.wrap() |> Enum.filter(&is_map/1)

    %Session{
      phase: Map.get(@phases, get_in(raw, ["timer", "phase"]), :other),
      role: position(me["assignedPosition"]),
      my_champion: champion(ids, me["championId"]) || champion(ids, me["championPickIntent"]),
      locked?:
        Enum.any?(
          actions,
          &(&1["actorCellId"] == cell and &1["type"] == "pick" and &1["completed"] == true)
        ),
      my_action: my_action(actions, cell),
      my_ban: my_ban(actions, cell, ids),
      allies:
        for member <- my_team, member["cellId"] != cell do
          %{
            champion: champion(ids, member["championId"]),
            intent: champion(ids, member["championPickIntent"]),
            role: position(member["assignedPosition"])
          }
        end,
      enemies: enemies(their_team, actions, ids),
      bans: bans(raw, actions, ids)
    }
  end

  defp my_action(actions, cell) do
    Enum.find_value(actions, fn action ->
      if action["actorCellId"] == cell and action["isInProgress"] == true and
           action["completed"] != true do
        case action["type"] do
          "ban" -> :ban
          "pick" -> :pick
          _ -> nil
        end
      end
    end)
  end

  defp my_ban(actions, cell, ids) do
    Enum.find_value(actions, fn action ->
      if action["actorCellId"] == cell and action["type"] == "ban" and
           action["completed"] == true,
         do: champion(ids, action["championId"])
    end)
  end

  defp enemies(their_team, actions, ids) do
    from_team =
      for member <- their_team, id = champion(ids, member["championId"]) do
        %{champion: id, role: position(member["assignedPosition"])}
      end

    from_actions =
      for action <- actions,
          action["type"] == "pick",
          action["isAllyAction"] == false,
          action["completed"] == true,
          id = champion(ids, action["championId"]) do
        %{champion: id, role: nil}
      end

    Enum.uniq_by(from_team ++ from_actions, & &1.champion)
  end

  defp bans(raw, actions, ids) do
    from_actions =
      for action <- actions, action["type"] == "ban", action["completed"] == true do
        action["championId"]
      end

    lists = Map.get(raw, "bans") || %{}

    (from_actions ++ List.wrap(lists["myTeamBans"]) ++ List.wrap(lists["theirTeamBans"]))
    |> Enum.map(&champion(ids, &1))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp champion(ids, id) when is_integer(id) and id > 0, do: Map.get(ids, Integer.to_string(id))
  defp champion(_ids, _id), do: nil

  defp position(value) when is_binary(value), do: Map.get(@positions, String.downcase(value))
  defp position(_value), do: nil

  @doc """
  Schlüssel der für Vorschläge relevanten Teile der Session: ändert er sich nicht, bleiben
  die Vorschläge gleich (die Seiten rechnen dann nicht neu).
  """
  @spec key(Session.t()) :: term()
  def key(%Session{} = s) do
    {s.role, s.my_champion, Enum.sort(s.bans),
     s.enemies |> Enum.map(&{&1.champion, &1.role}) |> Enum.sort(),
     s.allies |> Enum.flat_map(&[&1.champion, &1.intent]) |> Enum.reject(&is_nil/1) |> Enum.sort()}
  end

  @doc """
  Nicht (mehr) wählbare Champions (normalisiert, siehe `normalize/1`): gebannte, von
  Gegnern gepickte und von Mitspielern gepickte oder gehoverte. Der eigene Champion zählt nicht.
  """
  @spec unavailable(Session.t()) :: MapSet.t(String.t())
  def unavailable(%Session{} = s) do
    (s.bans ++
       Enum.map(s.enemies, & &1.champion) ++ Enum.flat_map(s.allies, &[&1.champion, &1.intent]))
    |> Enum.reject(&is_nil/1)
    |> MapSet.new(&normalize/1)
  end

  @doc """
  Champions, die kein Gegner mehr picken kann (für die Gegner-Vorhersage des Blind-Picks):
  gebannte, gepickte Gegner, Champions der Mitspieler (ohne bloße Hover) und der eigene,
  sobald er gelockt ist.
  """
  @spec taken(Session.t()) :: [String.t()]
  def taken(%Session{} = s) do
    mine = if s.locked?, do: [s.my_champion], else: []

    (s.bans ++ Enum.map(s.enemies, & &1.champion) ++ Enum.map(s.allies, & &1.champion) ++ mine)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  # ---------------------------------------------------------------------------
  # Rolle, Lane-Gegner
  # ---------------------------------------------------------------------------

  @doc "Häufigste `teamPosition` der Spiele (ohne Remakes) oder `nil`."
  @spec main_role([PlayerGame.t()]) :: String.t() | nil
  def main_role(games) do
    games
    |> playable()
    |> Enum.map(& &1.team_position)
    |> Enum.filter(&(&1 in Map.values(@positions)))
    |> Enum.frequencies()
    |> Enum.sort_by(fn {role, count} -> {-count, role} end)
    |> case do
      [{role, _} | _] -> role
      [] -> nil
    end
  end

  @doc "Rolle aus der Session, sonst die Hauptrolle: `{rolle, :assigned | :main_role | nil}`."
  @spec role(Session.t(), [PlayerGame.t()]) :: {String.t() | nil, :assigned | :main_role | nil}
  def role(%Session{role: role}, _games) when is_binary(role), do: {role, :assigned}

  def role(%Session{}, games) do
    case main_role(games) do
      nil -> {nil, nil}
      role -> {role, :main_role}
    end
  end

  @doc """
  Lane-Gegner: Gegner mit gleicher Position laut Session (`:position`), sonst der einzige
  Gegner, dessen Meta-Hauptrolle (`meta_roles`: `%{champion => rolle | nil}`) `role` ist
  (`:meta_role`); sonst `{nil, nil}`.
  """
  @spec lane_opponent(Session.t(), String.t() | nil, %{optional(String.t()) => String.t() | nil}) ::
          {String.t() | nil, :position | :meta_role | nil}
  def lane_opponent(_session, nil, _meta_roles), do: {nil, nil}

  def lane_opponent(%Session{enemies: enemies}, role, meta_roles) do
    with nil <- Enum.find(enemies, &(&1.role == role)),
         [enemy] <- Enum.filter(enemies, &(is_nil(&1.role) and meta_roles[&1.champion] == role)) do
      {enemy.champion, :meta_role}
    else
      %{champion: champion} -> {champion, :position}
      _none_or_many -> {nil, nil}
    end
  end

  # ---------------------------------------------------------------------------
  # Kandidaten (für die Meta-Abfragen der Shell)
  # ---------------------------------------------------------------------------

  @doc """
  Eigener Champion-Pool in `role`: die #{@pool_size} meistgespielten Champions
  `%{champion, games, wins}` (ohne Remakes), häufigste zuerst.
  """
  @spec pool([PlayerGame.t()], String.t() | nil) :: [
          %{champion: String.t(), games: pos_integer(), wins: non_neg_integer()}
        ]
  def pool(_games, nil), do: []

  def pool(games, role) do
    games
    |> playable()
    |> Enum.filter(&(&1.team_position == role and is_binary(&1.champion_name)))
    |> record_by(& &1.champion_name)
    |> Enum.take(@pool_size)
  end

  @doc """
  Ban-Kandidaten `%{champion, games, wins}` (eigene Spiele/Siege GEGEN ihn in `role`):
  eigene Lane-Gegner mit mindestens #{@min_ban_games} Spiel (häufigste zuerst, höchstens
  #{@ban_candidates}), dann die #{@ban_meta_candidates} Champions mit der höchsten Meta-Pickrate
  in `pick_rates` (`%{champion => Prozent}`), die noch fehlen (mit 0 Spielen).
  """
  @spec ban_candidates([PlayerGame.t()], String.t() | nil, %{optional(String.t()) => number()}) ::
          [%{champion: String.t(), games: non_neg_integer(), wins: non_neg_integer()}]
  def ban_candidates(games, role, pick_rates \\ %{})

  def ban_candidates(_games, nil, _pick_rates), do: []

  def ban_candidates(games, role, pick_rates) do
    own =
      games
      |> playable()
      |> Enum.filter(&(&1.team_position == role and is_binary(&1.opponent_champion_name)))
      |> record_by(& &1.opponent_champion_name)
      |> Enum.filter(&(&1.games >= @min_ban_games))
      |> Enum.take(@ban_candidates)

    known = MapSet.new(own, &normalize(&1.champion))

    meta =
      pick_rates
      |> Enum.filter(fn {champion, rate} -> is_binary(champion) and is_number(rate) end)
      |> Enum.sort_by(fn {champion, rate} -> {-rate, champion} end)
      |> Enum.take(@ban_meta_candidates)
      |> Enum.reject(fn {champion, _} -> MapSet.member?(known, normalize(champion)) end)
      |> Enum.map(fn {champion, _} -> %{champion: champion, games: 0, wins: 0} end)

    own ++ meta
  end

  @doc """
  Referenz-Champions für die Meta-Seite der Bans: der eigene Champion, falls gewählt,
  sonst die #{@ban_reference} meistgespielten der Rolle.
  """
  @spec ban_reference(Session.t(), [PlayerGame.t()], String.t() | nil) :: [String.t()]
  def ban_reference(%Session{my_champion: champion}, _games, _role) when is_binary(champion),
    do: [champion]

  def ban_reference(%Session{}, games, role),
    do: games |> pool(role) |> Enum.take(@ban_reference) |> Enum.map(& &1.champion)

  # ---------------------------------------------------------------------------
  # Ranking
  # ---------------------------------------------------------------------------

  @doc """
  Pick-Vorschläge, beste zuerst (siehe Moduldoku). Eingabe:

  - `session`, `games` (eigene Spiele), `role`, `opponent` (Lane-Gegner oder `nil`)
  - `meta_champions`: `%{champion => ChampionView | nil}` für den Pool
  - `meta_matchups`: `%{{champion, gegner} => MatchupView | nil}`
  - `names`: `%{id => Anzeigename}` für die Begründung
  - `draft`: Draft-Lage (`Draft.context/2`) oder fehlt/`nil` = ohne Zu-/Abschlag
  """
  @spec picks(map()) :: [Suggestion.t()]
  def picks(%{session: session, games: games, role: role} = input) do
    opponent = input[:opponent]
    unavailable = unavailable(session)
    names = Map.get(input, :names, %{})
    meta_champions = Map.get(input, :meta_champions, %{})
    meta_matchups = Map.get(input, :meta_matchups, %{})
    played = playable(games)
    baseline = PickScore.baseline(played, role)

    games
    |> pool(role)
    |> Enum.reject(&MapSet.member?(unavailable, normalize(&1.champion)))
    |> Enum.map(fn entry ->
      matchup = opponent && Map.get(meta_matchups, {entry.champion, opponent})

      {wins, count} =
        if opponent, do: versus(played, entry.champion, opponent, role), else: {0, 0}

      suggestion =
        if opponent && (count > 0 or match?(%MatchupView{}, matchup)) do
          lane = Reasons.lane(played, entry.champion, opponent, role)
          matchup_pick(entry, {opponent, role}, {wins, count}, matchup, {baseline, lane}, names)
        else
          champion_pick(entry, Map.get(meta_champions, entry.champion), names)
        end

      with_draft(suggestion, input[:draft])
    end)
    |> Enum.sort_by(&{-&1.score, -&1.pool_games, &1.champion})
  end

  defp matchup_pick(entry, {opponent, role}, versus, matchup, {baseline, lane}, names) do
    scored =
      %{
        champion: entry.champion,
        opponent: opponent,
        role: role,
        versus: versus,
        champion_record: {entry.wins, entry.games},
        baseline: baseline,
        meta: matchup
      }
      |> PickScore.pick()
      |> PickScore.with_reasons(lane, names)

    %Suggestion{
      champion: entry.champion,
      win_rate: scored.matchup,
      basis: :matchup,
      opponent: opponent,
      meta_source: scored.meta_source,
      pool_games: entry.games,
      score: scored.score,
      reason: scored.reasons |> Enum.take(@reason_sentences) |> Enum.join(" ")
    }
  end

  @doc """
  „Starke Konter (nicht in deinem Pool)“ gegen den Lane-Gegner: die Meta-Konter des
  Pick-Helfers (`PickHelper.Core.counters/5`: ≥ 50 Meta-Spiele, ≥ 52 %, höchstens 2 eigene
  Spiele in der Rolle) ohne nicht wählbare Champions und ohne Champions aus `pool/2`.
  Jeder Konter bekommt den Draft-Zuschlag (`draft`) auf den Rang-Wert und dessen Sätze an
  die Begründung angehängt; höchstens #{@counter_limit}, beste zuerst.

  Eingabe wie `picks/1`, dazu `meta_against`: alle Meta-Duelle gegen den Gegner in der
  Rolle (`Meta.matchups_against/2`). Ohne Lane-Gegner oder Rolle `[]`.
  """
  @spec counters(map()) :: [ElixirLolCode.PickHelper.Counter.t()]
  def counters(%{session: session, games: games, role: role} = input)
      when is_binary(role) do
    case input[:opponent] do
      opponent when is_binary(opponent) ->
        excluded =
          games
          |> pool(role)
          |> MapSet.new(&normalize(&1.champion))
          |> MapSet.union(unavailable(session))

        meta =
          input
          |> Map.get(:meta_against, [])
          |> Enum.reject(&MapSet.member?(excluded, normalize(&1.champion)))

        games
        |> PickScore.counters(opponent, role, meta, Map.get(input, :names, %{}))
        |> Enum.map(fn counter ->
          bonus = Draft.bonus(input[:draft], counter.champion)

          %{
            counter
            | score: Float.round(counter.score + bonus.points, 1),
              reasons: counter.reasons ++ Enum.map(bonus.reasons, &("Team: " <> &1.text <> "."))
          }
        end)
        |> Enum.sort_by(&{-&1.score, -&1.meta_games, &1.champion})
        |> Enum.take(@counter_limit)

      _none ->
        []
    end
  end

  def counters(_input), do: []

  defp with_draft(%Suggestion{} = suggestion, draft) do
    bonus = Draft.bonus(draft, suggestion.champion)
    %{suggestion | score: Float.round(suggestion.score + bonus.points, 1), draft: bonus}
  end

  defp champion_pick(entry, view, names) do
    {rate, meta_games, source} = meta_values(view)
    blended = Blend.win_rate(entry.wins, entry.games, rate, meta_games)
    meta_text = if rate, do: "Meta #{pct(rate)}", else: "keine Meta-Daten"

    %Suggestion{
      champion: entry.champion,
      win_rate: blended,
      basis: :champion,
      meta_source: source,
      pool_games: entry.games,
      score: score(entry.wins, entry.games, rate, meta_games),
      reason:
        "#{name(names, entry.champion)}: #{entry.games} Spiele in der Rolle, du " <>
          "#{pct(entry.wins / entry.games * 100)} · #{meta_text}"
    }
  end

  @doc """
  Ban-Vorschläge, höchster Bann-Wert zuerst, höchstens #{@ban_limit} (siehe Moduldoku).
  Eingabe wie `picks/1`; Meta-Duelle in `meta_matchups` für `{referenz, kandidat}` mit den
  Referenz-Champions aus `ban_reference/3` und den Kandidaten aus `ban_candidates/3`;
  `pick_rates`: `%{champion => Meta-Pickrate in der Rolle (Prozent)}`.
  """
  @spec bans(map()) :: [Suggestion.t()]
  def bans(%{session: session, games: games, role: role} = input) do
    unavailable = MapSet.union(unavailable(session), own(session))
    names = Map.get(input, :names, %{})
    meta_matchups = Map.get(input, :meta_matchups, %{})
    raw_rates = Map.get(input, :pick_rates, %{})
    pick_rates = Map.new(raw_rates, fn {champion, rate} -> {normalize(champion), rate} end)
    reference = ban_reference(session, games, role)
    role_games = games |> playable() |> Enum.count(&(&1.team_position == role))

    games
    |> ban_candidates(role, raw_rates)
    |> Enum.reject(&MapSet.member?(unavailable, normalize(&1.champion)))
    |> Enum.map(fn entry ->
      views = for ref <- reference, view = Map.get(meta_matchups, {ref, entry.champion}), do: view
      {rate, meta_games, source} = weighted_meta(views)
      threat = @prior - score(entry.wins, entry.games, rate, meta_games)
      pick_rate = Map.get(pick_rates, normalize(entry.champion))
      frequency = frequency(entry.games, role_games, pick_rate, pick_rates != %{})
      value = threat * frequency / 100

      ban = %{
        entry: entry,
        meta_rate: rate,
        pick_rate: pick_rate,
        own_share: if(role_games > 0, do: entry.games * 100 / role_games, else: 0.0)
      }

      {value, threat, frequency,
       %Suggestion{
         champion: entry.champion,
         win_rate: Blend.win_rate(entry.wins, entry.games, rate, meta_games),
         basis: :matchup,
         opponent: entry.champion,
         meta_source: source,
         score: Float.round(value, 2),
         frequency: Float.round(frequency * 1.0, 1),
         own_share: Float.round(ban.own_share * 1.0, 1),
         meta_pick_rate: pick_rate && Float.round(pick_rate * 1.0, 1),
         reason: ban_reason(ban, role, reference, names)
       }}
    end)
    |> Enum.filter(fn {_value, threat, frequency, _} -> threat > 0 and frequency > 0 end)
    |> Enum.sort_by(fn {value, _, _, s} -> {-value, -s.win_rate.own_games, s.champion} end)
    |> Enum.take(@ban_limit)
    |> Enum.map(&elem(&1, 3))
  end

  # Chance in Prozent, dass `champion` dein Lane-Gegner ist (siehe Moduldoku).
  defp frequency(own, role_games, pick_rate, true = _meta?),
    do: (own * 100 + @frequency_k * (pick_rate || 0.0) / 2) / (role_games + @frequency_k)

  defp frequency(_own, 0, _pick_rate, false), do: 0.0
  defp frequency(own, role_games, _pick_rate, false), do: own * 100 / role_games

  defp ban_reason(%{entry: entry} = ban, role, reference, names) do
    own =
      if entry.games > 0 do
        "du #{entry.wins} von #{entry.games} gegen ihn gewonnen, in #{whole_pct(ban.own_share)} " <>
          "deiner #{Map.get(@role_labels, role, role)}-Spiele dabei"
      else
        "noch kein eigenes Duell"
      end

    pick = if ban.pick_rate, do: ", Meta-Pickrate #{whole_pct(ban.pick_rate)}", else: ""

    meta =
      cond do
        is_nil(ban.meta_rate) -> "keine Meta-Daten zum Duell"
        match?([_], reference) -> "Meta #{pct(ban.meta_rate)} für #{name(names, hd(reference))}"
        true -> "Meta #{pct(ban.meta_rate)} für deinen Pool"
      end

    "Banne #{name(names, entry.champion)}: #{own}#{pick} · #{meta}"
  end

  defp whole_pct(value) when value > 0 and value < 1, do: "< 1 %"
  defp whole_pct(value), do: "#{round(value)} %"

  defp own(%Session{my_champion: nil}), do: MapSet.new()
  defp own(%Session{my_champion: champion}), do: MapSet.new([normalize(champion)])

  # Meta-Winraten mehrerer Referenz-Champions, nach Spielen gewichtet; Quelle = die mit den
  # meisten Spielen (Patches/Ligen sind für alle gleich), Spielzahl = Summe.
  defp weighted_meta([]), do: {nil, 0, nil}

  defp weighted_meta(views) do
    views = Enum.filter(views, &(is_number(&1.win_rate) and &1.games > 0))

    case views do
      [] ->
        {nil, 0, nil}

      views ->
        games = views |> Enum.map(& &1.games) |> Enum.sum()
        rate = (views |> Enum.map(&(&1.win_rate * &1.games)) |> Enum.sum()) / games
        %Source{} = source = Enum.max_by(views, & &1.games).source

        {Float.round(rate, 1), games,
         %{source | games: games, low_sample?: games < source.min_games}}
    end
  end

  defp meta_values(%{win_rate: rate, games: games, source: source}) when is_number(rate),
    do: {rate * 1.0, games, source}

  defp meta_values(_view), do: {nil, 0, nil}

  defp score(wins, games, rate, meta_games),
    do: Blend.win_rate(wins, games, rate || @prior, meta_games).value

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  @doc "Vergleichsschlüssel für Champion-Namen (klein, nur Buchstaben/Ziffern)."
  @spec normalize(String.t()) :: String.t()
  def normalize(name), do: name |> String.downcase() |> String.replace(~r/[^a-z0-9]/u, "")

  defp versus(games, champion, opponent, role) do
    {c, o} = {normalize(champion), normalize(opponent)}

    games
    |> Enum.filter(
      &(&1.team_position == role and is_binary(&1.champion_name) and
          is_binary(&1.opponent_champion_name) and normalize(&1.champion_name) == c and
          normalize(&1.opponent_champion_name) == o)
    )
    |> then(&{Enum.count(&1, fn game -> game.win end), length(&1)})
  end

  defp record_by(games, key_fun) do
    games
    |> Enum.group_by(key_fun)
    |> Enum.map(fn {champion, list} ->
      %{champion: champion, games: length(list), wins: Enum.count(list, & &1.win)}
    end)
    |> Enum.sort_by(&{-&1.games, &1.champion})
  end

  defp playable(games), do: Enum.reject(games, & &1.remake)

  defp name(names, id), do: Map.get(names, id, id)

  defp pct(value) do
    (value * 1.0)
    |> Float.round(1)
    |> :erlang.float_to_binary(decimals: 1)
    |> String.replace(".", ",")
    |> Kernel.<>(" %")
  end
end
