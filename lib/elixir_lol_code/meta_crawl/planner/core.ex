defmodule ElixirLolCode.MetaCrawl.Planner.Core do
  @moduledoc """
  Functional Core des Meta-Crawler-Planers (`MetaCrawl.Planner`): reine Entscheidungen,
  alle Daten, Zeit und Config kommen als Argument.

  ## Ranglisten-Cursor

  Die Divisionen (`tiers` × IV..I, z. B. Silber IV … Gold I) werden reihum abgefragt –
  jede Abfrage geht an die NÄCHSTE Division, jede Division merkt sich ihre Seite. So
  kommen früh Spieler aus allen Divisionen statt tausender Seiten Silber IV. Eine leere
  Seite (hinter der letzten) setzt die Division auf Seite 1 zurück. Zustand als
  JSON-Map: `%{"next" => index, "pages" => %{"SILVER IV" => 3, …}}`.

  ## Gezielt vs. breit

  Ein Spieler ist **gezielt** (`:targeted`), wenn er laut bisherigen Spielen Mid/Top
  spielt bzw. schon einen Champion aus dem Pool des Nutzers gespielt hat – das steckt in
  seiner gelernten `priority` (≥ 60, siehe `learn/3`). Alle anderen (auch noch
  unbekannte aus der Rangliste) sind **breit** (`:broad`).

  Der Anteil gezielter Spiele wird über **Kontingente** gesteuert, nicht über die
  Job-Priorität: alle Jobs bekommen dieselbe Priorität, der Runner arbeitet sie also in
  Einreihungsreihenfolge ab (FIFO) – verarbeiteter Anteil = eingereihter Anteil, nichts
  verhungert. Vor jedem Match-Listen-Abruf wählt `pick_player/3` die Klasse, die gemessen
  an `pool_share` im Rückstand ist (Zähler `mix`, gedämpft, damit eine lange Durststrecke
  nicht zu einer ebenso langen Aufholjagd führt). Fehlt die gewünschte Klasse unter den
  fälligen Spielern, wird die andere genommen (der Crawler steht nie still).
  """

  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.MetaCrawl.{MatchJob, Player}

  @divisions ~w(IV III II I)
  @targeted_roles ~w(MIDDLE TOP)
  @targeted_priority 60
  @default_priority 50
  @job_priority 50

  @role_bonus 10
  @pool_bonus 10
  @miss_malus 10

  @mix_cap 400

  @hour 3_600
  @day 86_400
  @targeted_interval 1 * @day
  @broad_interval 3 * @day
  @error_interval 6 * @hour

  @type class :: :targeted | :broad
  @type mix :: %{String.t() => number()}
  @type ladder :: %{String.t() => term()}

  # -- Rangliste ---------------------------------------------------------------

  @doc "Alle Divisionen in Abfrage-Reihenfolge, z. B. `[{\"SILVER\", \"IV\"}, …, {\"GOLD\", \"I\"}]`."
  @spec ladder_slots([String.t()]) :: [{String.t(), String.t()}]
  def ladder_slots(tiers), do: for(tier <- tiers, division <- @divisions, do: {tier, division})

  @doc """
  Nächste Ranglisten-Abfrage aus dem Cursor (`nil` = neu): `{tier, division, page}`.
  `nil` ohne konfigurierte Tiers.
  """
  @spec next_ladder_request(ladder() | nil, [String.t()]) ::
          {String.t(), String.t(), pos_integer()} | nil
  def next_ladder_request(_cursor, []), do: nil

  def next_ladder_request(cursor, tiers) do
    slots = ladder_slots(tiers)
    cursor = cursor || %{}
    index = cursor |> Map.get("next", 0) |> clamp_index(length(slots))
    {tier, division} = Enum.at(slots, index)
    page = cursor |> Map.get("pages", %{}) |> Map.get(slot_key(tier, division), 1)
    {tier, division, max(page, 1)}
  end

  @doc """
  Cursor nach einer Abfrage: nächste Division; die abgefragte Division geht eine Seite
  weiter bzw. nach einer leeren Seite zurück auf Seite 1.
  """
  @spec advance_ladder(
          ladder() | nil,
          [String.t()],
          {String.t(), String.t(), pos_integer()},
          entries_count :: non_neg_integer()
        ) :: ladder()
  def advance_ladder(cursor, tiers, {tier, division, page}, entries_count) do
    cursor = cursor || %{}
    slots = ladder_slots(tiers)
    index = cursor |> Map.get("next", 0) |> clamp_index(length(slots))
    next_page = if entries_count == 0, do: 1, else: page + 1

    %{
      "next" => rem(index + 1, max(length(slots), 1)),
      "pages" => cursor |> Map.get("pages", %{}) |> Map.put(slot_key(tier, division), next_page)
    }
  end

  @doc """
  Cursor nach einer fehlgeschlagenen Abfrage: nächste Division, die Seite bleibt (eine
  dauerhaft kaputte Division blockiert so nicht die anderen).
  """
  @spec skip_ladder(ladder() | nil, [String.t()]) :: ladder()
  def skip_ladder(cursor, tiers) do
    cursor = cursor || %{}
    size = length(ladder_slots(tiers))
    index = cursor |> Map.get("next", 0) |> clamp_index(size)
    %{"next" => rem(index + 1, max(size, 1)), "pages" => Map.get(cursor, "pages", %{})}
  end

  defp slot_key(tier, division), do: "#{tier} #{division}"

  defp clamp_index(index, size) when is_integer(index) and index >= 0 and index < size, do: index
  defp clamp_index(_index, _size), do: 0

  @doc """
  league-v4-Einträge → `Player`s (Start-Priorität #{@default_priority}, Rolle unbekannt).
  Einträge ohne `puuid`, inaktive und andere Queues fallen weg.
  """
  @spec ladder_players([map()], String.t()) :: [Player.t()]
  def ladder_players(entries, platform) do
    for %{"puuid" => puuid, "tier" => tier} = entry <- entries,
        is_binary(puuid) and puuid != "",
        is_binary(tier),
        entry["inactive"] != true,
        entry["queueType"] in [nil, "RANKED_SOLO_5x5"] do
      %Player{
        puuid: puuid,
        platform: platform,
        tier: tier,
        division: entry["rank"],
        priority: @default_priority
      }
    end
  end

  # -- Champion-Pool -------------------------------------------------------------

  @doc """
  Champion-Pool des Nutzers aus den gespeicherten Solo/Duo-Spielen der getrackten
  Spieler: die `own` meistgespielten eigenen Champions auf Mid/Top plus deren
  `opponents` häufigste Lane-Gegner (aus genau diesen Spielen). Remakes zählen nicht.
  Gleichstand → alphabetisch. Ergebnis sortiert, ohne Doppelte.
  """
  @spec champion_pool([PlayerGame.t()], keyword()) :: [String.t()]
  def champion_pool(games, opts \\ []) do
    own_limit = Keyword.get(opts, :own, 10)
    opponent_limit = Keyword.get(opts, :opponents, 15)

    lane_games =
      Enum.filter(games, fn game ->
        game.team_position in @targeted_roles and not game.remake and
          is_binary(game.champion_name)
      end)

    own = top_names(lane_games, & &1.champion_name, own_limit)
    own_set = MapSet.new(own)

    opponents =
      lane_games
      |> Enum.filter(&(&1.champion_name in own_set and is_binary(&1.opponent_champion_name)))
      |> top_names(& &1.opponent_champion_name, opponent_limit)

    (own ++ opponents) |> Enum.uniq() |> Enum.sort()
  end

  defp top_names(games, fun, limit) do
    games
    |> Enum.frequencies_by(fun)
    |> Enum.sort_by(fn {name, count} -> {-count, name} end)
    |> Enum.take(limit)
    |> Enum.map(&elem(&1, 0))
  end

  @doc "Ist der gecachte Pool (`%{\"computed_at\" => unix, \"champions\" => [...]}`) noch frisch?"
  @spec pool_fresh?(map() | nil, DateTime.t(), pos_integer()) :: boolean()
  def pool_fresh?(%{"computed_at" => at, "champions" => list}, now, max_age_seconds)
      when is_integer(at) and is_list(list),
      do: DateTime.to_unix(now) - at < max_age_seconds

  def pool_fresh?(_cached, _now, _max_age_seconds), do: false

  @doc "Pool als JSON-fähiger Cache-Eintrag."
  @spec pool_state([String.t()], DateTime.t()) :: map()
  def pool_state(champions, now),
    do: %{"computed_at" => DateTime.to_unix(now), "champions" => champions}

  # -- Klassen & Auswahl ------------------------------------------------------

  @doc "Prioritäten der gezielten Spieler (für `CrawlStore.due_players_in/3`)."
  @spec targeted_priorities() :: Range.t()
  def targeted_priorities, do: @targeted_priority..100

  @doc "Prioritäten der breiten Spieler (für `CrawlStore.due_players_in/3`)."
  @spec broad_priorities() :: Range.t()
  def broad_priorities, do: 0..(@targeted_priority - 1)

  @doc "Gezielt (Mid/Top bzw. Pool-Champion gesehen) oder breit?"
  @spec class(Player.t()) :: class()
  def class(%Player{priority: priority}) when priority >= @targeted_priority, do: :targeted
  def class(%Player{}), do: :broad

  @doc """
  Welche Klasse ist dran? Die, deren Anteil an den bisher eingereihten Spielen (`mix`)
  hinter dem Ziel liegt; bei Gleichstand `:targeted`.
  """
  @spec wanted_class(mix() | nil, float()) :: class()
  def wanted_class(mix, pool_share) do
    targeted = mix_value(mix, "targeted")
    total = targeted + mix_value(mix, "broad")

    if targeted <= pool_share * total, do: :targeted, else: :broad
  end

  @doc """
  Wählt aus den fälligen Spielern (Reihenfolge wie `CrawlStore.due_players/2`) den nächsten:
  den ersten der gewünschten Klasse, sonst den ersten überhaupt. `nil` ohne Kandidaten.
  """
  @spec pick_player([Player.t()], mix() | nil, float()) :: {Player.t(), class()} | nil
  def pick_player([], _mix, _pool_share), do: nil

  def pick_player(players, mix, pool_share) do
    wanted = wanted_class(mix, pool_share)
    player = Enum.find(players, hd(players), &(class(&1) == wanted))
    {player, class(player)}
  end

  @doc "Zählt `count` neu eingereihte Spiele der Klasse; gedämpft (Summe ≤ #{@mix_cap})."
  @spec record_mix(mix() | nil, class(), non_neg_integer()) :: mix()
  def record_mix(mix, class, count) do
    key = Atom.to_string(class)
    mix = %{"targeted" => mix_value(mix, "targeted"), "broad" => mix_value(mix, "broad")}
    mix = Map.update!(mix, key, &(&1 + count))
    total = mix["targeted"] + mix["broad"]

    if total > @mix_cap do
      factor = @mix_cap / total
      Map.new(mix, fn {k, v} -> {k, v * factor} end)
    else
      mix
    end
  end

  defp mix_value(nil, _key), do: 0
  defp mix_value(mix, key), do: Map.get(mix, key, 0)

  @doc "Braucht es neue Spieler aus der Rangliste? (zu wenige fällige breite Spieler)"
  @spec need_ladder?([Player.t()], pos_integer()) :: boolean()
  def need_ladder?(due_players, min_broad) do
    Enum.count(due_players, &(class(&1) == :broad)) < min_broad
  end

  # -- Match-Listen --------------------------------------------------------------

  @doc "Epoch-Sekunden für `startTime`: nur Spiele der letzten `days` Tage."
  @spec start_time(DateTime.t(), pos_integer()) :: integer()
  def start_time(now, days), do: DateTime.to_unix(now) - days * @day

  @doc """
  Jobs für die noch nicht gezählten Match-IDs eines Spielers (Reihenfolge bleibt, Doppelte
  und bereits gezählte fallen weg). Alle mit derselben Priorität (→ FIFO beim Runner).
  """
  @spec jobs([String.t()], MapSet.t(String.t()), Player.t(), String.t()) :: [MatchJob.t()]
  def jobs(match_ids, seen, %Player{} = player, region) do
    for id <- Enum.uniq(match_ids), not MapSet.member?(seen, id) do
      %MatchJob{
        match_id: id,
        region: region,
        tier: player.tier,
        source_puuid: player.puuid,
        priority: @job_priority
      }
    end
  end

  @doc """
  Spieler nach dem Abruf seiner Match-Liste: `last_crawled_at` = jetzt, nächster Abruf
  nach #{div(@targeted_interval, @hour)} h (gezielt) bzw. #{div(@broad_interval, @hour)} h
  (breit). Nach einem Fehler: in #{div(@error_interval, @hour)} h erneut.
  """
  @spec crawled(Player.t(), :ok | :error, DateTime.t()) :: Player.t()
  def crawled(%Player{} = player, :ok, now) do
    %{player | last_crawled_at: now, next_crawl_at: DateTime.add(now, interval(player), :second)}
  end

  def crawled(%Player{} = player, :error, now),
    do: %{player | next_crawl_at: DateTime.add(now, @error_interval, :second)}

  defp interval(player) do
    case class(player) do
      :targeted -> @targeted_interval
      :broad -> @broad_interval
    end
  end

  # -- Feedback ----------------------------------------------------------------

  @doc """
  Lernt aus einem ausgewerteten Spiel des Spielers: `main_role` = Rolle in diesem Spiel
  (falls bekannt); Priorität +#{@role_bonus} für Mid/Top, +#{@pool_bonus} für einen
  Pool-Champion, sonst −#{@miss_malus} (0..100). Wechselt dadurch die Klasse, richtet
  sich `next_crawl_at` nach dem neuen Abstand ab `last_crawled_at`.
  """
  @spec learn(Player.t(), %{role: String.t() | nil, champion: String.t() | nil}, [String.t()]) ::
          Player.t()
  def learn(%Player{} = player, participant, pool) do
    role = Map.get(participant, :role)
    champion = Map.get(participant, :champion)

    delta =
      case {role in @targeted_roles, champion in pool} do
        {false, false} -> -@miss_malus
        {lane?, pool?} -> bonus(lane?, @role_bonus) + bonus(pool?, @pool_bonus)
      end

    learned = %{
      player
      | main_role: if(is_binary(role) and role != "", do: role, else: player.main_role),
        priority: (player.priority + delta) |> max(0) |> min(100)
    }

    reschedule(learned, class(player) != class(learned))
  end

  @doc """
  Mid/Top-Mitspieler eines ausgewerteten Spiels als neue gezielte Spieler: Liga des Jobs,
  Division des Quell-Spielers (Matchmaking hält die Lobby eng beieinander), Priorität
  #{@targeted_priority} (+#{@pool_bonus} für einen Pool-Champion), sofort fällig. Ohne
  Liga im Job → keine.
  """
  @spec lobby_players(MatchJob.t(), Player.t() | nil, [map()], [String.t()], String.t()) ::
          [Player.t()]
  def lobby_players(%MatchJob{tier: tier} = job, source, participants, pool, platform)
      when is_binary(tier) do
    for %{puuid: puuid} = participant <- participants,
        is_binary(puuid) and puuid != "" and puuid != job.source_puuid,
        Map.get(participant, :role) in @targeted_roles do
      %Player{
        puuid: puuid,
        platform: platform,
        tier: tier,
        division: source && source.division,
        main_role: participant.role,
        priority: @targeted_priority + bonus(Map.get(participant, :champion) in pool, @pool_bonus)
      }
    end
    |> Enum.uniq_by(& &1.puuid)
  end

  def lobby_players(_job, _source, _participants, _pool, _platform), do: []

  defp bonus(true, value), do: value
  defp bonus(false, _value), do: 0

  defp reschedule(%Player{last_crawled_at: %DateTime{} = at} = player, true),
    do: %{player | next_crawl_at: DateTime.add(at, interval(player), :second)}

  defp reschedule(player, _class_changed), do: player
end
