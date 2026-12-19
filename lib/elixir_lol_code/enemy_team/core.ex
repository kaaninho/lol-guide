defmodule ElixirLolCode.EnemyTeam.Core do
  @moduledoc """
  Functional Core für „Gegner-Team auf einen Blick“ im laufenden Spiel. Nur reine
  Funktionen; Schadensdaten, Kataloge (Data Dragon) und der Live-Snapshot kommen als Argument.

  ## 1. Schadensprofil

  `damage_profiles/1` aggregiert je Champion (`championName` aus match-v5) den Anteil
  körperlich / magisch / echt am Schaden gegen Champions – erst je Spiel, dann Ø über die
  Spiele (jedes Spiel zählt gleich, egal wie viel Schaden). Quelle sind alle 10 Teilnehmer
  aller gespeicherten Spiele. Ab `#{5}` Spielen (`min_games`) gilt das echte Profil, sonst
  wird aus Riots grober Einstufung `info.attack`/`info.magic` geschätzt (ohne echten
  Schaden). Das Teamprofil ist der ungewichtete Ø der bekannten Gegner.

  Vorrang haben Meta-Profile (Silber/Gold, `with_meta/2`): ab `#{30}` Meta-Spielen ersetzen
  sie das Profil aus den eigenen gespeicherten Spielen – sie beruhen auf viel mehr Spielen
  und dem aktuellen Patch.

  Hauptschaden eines Champions (`damage_kind/1`): ≥ 60 % körperlich → `:physical`,
  ≥ 60 % magisch → `:magic`, sonst `:mixed`.

  ## 2. Bedrohungen (Konstanten unten, pragmatisch und bewusst klein)

  - **Heilung**: Champion mit Heilung im Kit (`ItemAdvice.Core.healing_champions/0`) oder
    mindestens zwei Gegner mit Lebensraub-/Omnivampir-Items (nur mit Live-Daten) –
    dieselbe Regel wie `ItemAdvice`.
  - **Viel harte Kontrolle**: mindestens zwei Gegner aus `hard_cc_champions/0`.
  - **Viel Frontline**: mindestens zwei Gegner mit Data-Dragon-Haupttag `Tank`.
  - **Assassinen**: mindestens ein Gegner mit Haupttag `Assassin`.
  - **Unsichtbarkeit**: mindestens ein Gegner aus `stealth_champions/0` → Kontrollwards/Sweeper.

  ## 3. Wer ist gefüttert (nur mit Live-Client-Daten, nur Tab-Taste-Infos)

  Stärke = Item-Gold + 200 × Level + 150 × Kills + 50 × Assists − 150 × Tode (≥ 0).
  Ab drei Gegnern mit Live-Daten wird mit dem Gegner-Ø verglichen: „gefüttert“ ab 125 %
  des Ø und mindestens 800 darüber, „hinten“ ab 75 % und mindestens 800 darunter.

  ## 4. Hinweise (höchstens drei)

  Reihenfolge: Schadens-Hinweis (≥ 60 % eines Schadenstyps bei mindestens drei bekannten
  Gegnern; ab 70 % mit dem Zusatz, dass die andere Resistenz kaum lohnt; gefütterte
  Gegner dieses Schadenstyps werden genannt; gemischt ab je 30 %), gefütterte Gegner,
  dann die Bedrohungen in obiger Reihenfolge.
  """

  alias ElixirLolCode.EnemyTeam.{DamageProfile, Enemy, Live, Report, TeamDamage, Threat}
  alias ElixirLolCode.ItemAdvice.Core, as: ItemAdviceCore
  alias ElixirLolCode.LiveClient.{Player, Snapshot}
  alias ElixirLolCode.Meta.DamageShare

  @min_games 5
  @meta_min_games 30
  @main_share 0.6
  @strong_share 0.7
  @mixed_share 0.3
  @min_known_enemies 3
  @max_tips 3

  @level_value 200
  @kill_value 150
  @assist_value 50
  @death_value 150
  @min_live_enemies 3
  @fed_ratio 1.25
  @behind_ratio 0.75
  @min_gap 800

  @min_hard_cc 2
  @min_tanks 2
  @min_vampires 2

  # Champions mit viel harter Kontrolle (Stun, Knock-up, Root, Suppression; Data-Dragon-IDs).
  @hard_cc_champions ~w(Alistar Amumu Annie Ashe Bard Blitzcrank Braum Chogath Galio Gragas
                        JarvanIV Kennen Leona Lissandra Lux Malphite Maokai Morgana Nami Nautilus
                        Neeko Ornn Poppy Pyke Rakan Rammus Rell Sejuani Seraphine Skarner Sion
                        Taric Thresh TwistedFate Veigar Vi Warwick Zac Zyra)

  # Champions mit Unsichtbarkeit/Tarnung im Kit (Data-Dragon-IDs).
  @stealth_champions ~w(Akali Evelynn KhaZix MonkeyKing Neeko Pyke Qiyana Rengar Senna Shaco
                        Talon Teemo Twitch Vayne)

  @threat_order [:healing, :stealth, :hard_cc, :assassins, :frontline]

  @type sample :: %{
          champion_name: String.t() | nil,
          physical: non_neg_integer() | nil,
          magic: non_neg_integer() | nil,
          true_damage: non_neg_integer() | nil
        }

  @typedoc "Echte Profile je Champion, Schlüssel = Champion-ID in Kleinbuchstaben."
  @type profiles :: %{optional(String.t()) => DamageProfile.t()}

  @typedoc "Ein Gegner aus dem Spectator-Spiel (z. B. `LiveGame.Participant`)."
  @type enemy_input :: %{
          required(:champion_id) => String.t() | nil,
          required(:champion_name) => String.t(),
          optional(atom()) => term()
        }

  @type input :: %{
          required(:enemies) => [enemy_input()],
          optional(:snapshot) => Snapshot.t() | nil,
          optional(:profiles) => profiles(),
          optional(:champions) => map(),
          optional(:items) => map()
        }

  @doc "Mindestanzahl Spiele für ein echtes Champion-Profil (Default)."
  @spec min_games() :: pos_integer()
  def min_games, do: @min_games

  @doc "Champions mit viel harter Kontrolle (Data-Dragon-IDs)."
  @spec hard_cc_champions() :: [String.t()]
  def hard_cc_champions, do: @hard_cc_champions

  @doc "Champions mit Unsichtbarkeit/Tarnung (Data-Dragon-IDs)."
  @spec stealth_champions() :: [String.t()]
  def stealth_champions, do: @stealth_champions

  # ---------------------------------------------------------------------------
  # Gesamtanalyse
  # ---------------------------------------------------------------------------

  @doc """
  Analyse des Gegnerteams. `enemies` aus dem Spectator-Spiel (Reihenfolge bleibt),
  `snapshot` (Live Client, optional) muss zum Spieler gehören – dessen `enemies` werden über
  die Champion-ID (sonst den Namen) zugeordnet. `champions` = `StaticData.champions/1`,
  `items` = `StaticData.items/1`. Option `min_games` (Default #{@min_games}).
  """
  @spec analyze(input(), keyword()) :: Report.t()
  def analyze(%{enemies: enemies} = input, opts \\ []) do
    min_games = Keyword.get(opts, :min_games, @min_games)
    profiles = Map.get(input, :profiles, %{})
    champions = Map.get(input, :champions, %{})
    items = Map.get(input, :items, %{})
    snapshot = Map.get(input, :snapshot)

    players = live_players(enemies, snapshot)
    lives = live_stats(players, items)

    base =
      [enemies, players, lives]
      |> Enum.zip()
      |> Enum.map(fn {enemy, player, live} ->
        {%Enemy{
           champion_id: enemy.champion_id,
           champion_name: enemy.champion_name,
           damage: damage_profile(enemy.champion_id, profiles, champions, min_games),
           live: live
         }, player}
      end)

    {threats, kinds} = threats(base, champions, items)
    enemies = Enum.map(base, fn {enemy, _player} -> %{enemy | threats: kinds[enemy] || []} end)
    damage = team_damage(Enum.map(enemies, & &1.damage))
    live? = Enum.any?(players)

    %Report{
      damage: damage,
      enemies: enemies,
      threats: threats,
      tips: tips(damage, enemies, threats),
      live?: live?,
      game_time: if(live?, do: snapshot.game_time),
      min_games: min_games,
      meta: meta_summary(enemies)
    }
  end

  # ---------------------------------------------------------------------------
  # 1. Schadensprofil
  # ---------------------------------------------------------------------------

  @doc """
  Echte Schadensprofile je Champion aus Teilnehmer-Datensätzen (`Ports.MatchStore`
  `participant_damage/1`). Datensätze ohne Namen, mit fehlenden/negativen Werten oder ohne
  Schaden werden ignoriert. Schlüssel: Champion-Name in Kleinbuchstaben.
  """
  @spec damage_profiles([sample()]) :: profiles()
  def damage_profiles(samples) do
    samples
    |> Enum.flat_map(&shares/1)
    |> Enum.group_by(fn {name, _shares} -> key(name) end)
    |> Map.new(fn {key, [{name, _} | _] = entries} ->
      games = length(entries)
      {physical, magic, true_damage} = sum_shares(Enum.map(entries, &elem(&1, 1)))

      {key,
       %DamageProfile{
         champion_id: name,
         physical: physical / games,
         magic: magic / games,
         true_damage: true_damage / games,
         games: games,
         source: :matches
       }}
    end)
  end

  @doc """
  Legt Meta-Schadensprofile (`Meta.damage_profiles/0`, Schlüssel = Champion-ID klein) über
  die eigenen: ab `#{@meta_min_games}` Meta-Spielen gilt das Meta-Profil (`source: :meta`),
  sonst bleibt das eigene.
  """
  @spec with_meta(profiles(), %{optional(String.t()) => DamageShare.t()}) :: profiles()
  def with_meta(profiles, meta) do
    Enum.reduce(meta, profiles, fn
      {key, %DamageShare{games: games} = share}, acc when games >= @meta_min_games ->
        Map.put(acc, key, %DamageProfile{
          champion_id: share.champion,
          physical: share.physical,
          magic: share.magic,
          true_damage: share.true_damage,
          games: games,
          patches: share.patches,
          source: :meta
        })

      _too_few, acc ->
        acc
    end)
  end

  defp meta_summary(enemies) do
    case Enum.filter(enemies, &(&1.damage.source == :meta)) do
      [] ->
        nil

      from_meta ->
        patches =
          from_meta
          |> Enum.flat_map(& &1.damage.patches)
          |> ElixirLolCode.Meta.Core.sort_patches()

        %{patches: patches, enemies: length(from_meta)}
    end
  end

  defp shares(%{champion_name: name, physical: p, magic: m, true_damage: t})
       when is_binary(name) and name != "" and is_integer(p) and is_integer(m) and
              is_integer(t) and p >= 0 and m >= 0 and t >= 0 and p + m + t > 0 do
    total = p + m + t
    [{name, {p / total, m / total, t / total}}]
  end

  defp shares(_sample), do: []

  defp sum_shares(shares) do
    Enum.reduce(shares, {0.0, 0.0, 0.0}, fn {p, m, t}, {sp, sm, st} ->
      {sp + p, sm + m, st + t}
    end)
  end

  @doc """
  Profil eines Champions: echtes Profil ab `min_games` Spielen, sonst Schätzung aus
  Data Dragon (`games` = gefundene echte Spiele), sonst `source: :unknown`.
  """
  @spec damage_profile(String.t() | nil, profiles(), map(), pos_integer()) :: DamageProfile.t()
  def damage_profile(champion_id, profiles, champions, min_games \\ @min_games)

  def damage_profile(nil, _profiles, _champions, _min_games), do: %DamageProfile{}

  def damage_profile(champion_id, profiles, champions, min_games) do
    case Map.get(profiles, key(champion_id)) do
      %DamageProfile{games: games} = profile when games >= min_games ->
        %{profile | champion_id: champion_id}

      found ->
        games = if found, do: found.games, else: 0
        estimate(champion_id, Map.get(champions, champion_id), games)
    end
  end

  defp estimate(champion_id, %{attack: attack, magic: magic}, games)
       when is_integer(attack) and is_integer(magic) and attack + magic > 0 do
    %DamageProfile{
      champion_id: champion_id,
      physical: attack / (attack + magic),
      magic: magic / (attack + magic),
      true_damage: 0.0,
      games: games,
      source: :ddragon
    }
  end

  defp estimate(champion_id, _profile, games),
    do: %DamageProfile{champion_id: champion_id, games: games}

  @doc "Hauptschaden eines Profils: `:physical`, `:magic`, `:mixed` oder `nil` (unbekannt)."
  @spec damage_kind(DamageProfile.t()) :: :physical | :magic | :mixed | nil
  def damage_kind(%DamageProfile{source: :unknown}), do: nil
  def damage_kind(%DamageProfile{physical: p}) when p >= @main_share, do: :physical
  def damage_kind(%DamageProfile{magic: m}) when m >= @main_share, do: :magic
  def damage_kind(%DamageProfile{}), do: :mixed

  @doc "Teamprofil: ungewichteter Ø der bekannten Profile (`:unknown` zählt nicht)."
  @spec team_damage([DamageProfile.t()]) :: TeamDamage.t()
  def team_damage(profiles) do
    known = Enum.reject(profiles, &(&1.source == :unknown))

    case length(known) do
      0 ->
        %TeamDamage{}

      n ->
        %TeamDamage{
          physical: Enum.sum_by(known, & &1.physical) / n,
          magic: Enum.sum_by(known, & &1.magic) / n,
          true_damage: Enum.sum_by(known, & &1.true_damage) / n,
          known: n,
          from_meta: Enum.count(known, &(&1.source == :meta)),
          from_matches: Enum.count(known, &(&1.source == :matches)),
          from_ddragon: Enum.count(known, &(&1.source == :ddragon))
        }
    end
  end

  # ---------------------------------------------------------------------------
  # 2. Bedrohungen
  # ---------------------------------------------------------------------------

  # base = [{Enemy, Player | nil}] → {[Threat], %{Enemy => [kind]}}
  defp threats(base, champions, items) do
    flagged =
      for {enemy, player} <- base do
        {enemy, flags(enemy, player, champions, items)}
      end

    with_flag = fn flag -> for {enemy, flags} <- flagged, flag in flags, do: enemy end

    kit_healers = with_flag.(:heal_kit)
    vampires = Enum.reject(with_flag.(:heal_items), &(&1 in kit_healers))

    candidates = %{
      healing:
        if(kit_healers != [] or length(vampires) >= @min_vampires,
          do: healing_threat(kit_healers, vampires)
        ),
      hard_cc: at_least(with_flag.(:hard_cc), @min_hard_cc, &hard_cc_threat/1),
      frontline: at_least(with_flag.(:tank), @min_tanks, &frontline_threat/1),
      assassins: at_least(with_flag.(:assassin), 1, &assassins_threat/1),
      stealth: at_least(with_flag.(:stealth), 1, &stealth_threat/1)
    }

    threats = for kind <- @threat_order, threat = candidates[kind], do: threat

    kinds =
      Map.new(flagged, fn {enemy, _flags} ->
        {enemy, for(t <- threats, enemy.champion_name in t.champions, do: t.kind)}
      end)

    {threats, kinds}
  end

  defp flags(%Enemy{champion_id: id}, player, champions, items) do
    tags = champions |> Map.get(id, %{}) |> Map.get(:tags, [])
    owned = if player, do: player.items, else: []

    [
      id in ItemAdviceCore.healing_champions() && :heal_kit,
      Enum.any?(owned, &ItemAdviceCore.heal_item?(items, &1)) && :heal_items,
      id in @hard_cc_champions && :hard_cc,
      List.first(tags) == "Tank" && :tank,
      List.first(tags) == "Assassin" && :assassin,
      id in @stealth_champions && :stealth
    ]
    |> Enum.filter(& &1)
  end

  defp at_least(enemies, min, build) when length(enemies) >= min and enemies != [],
    do: build.(enemies)

  defp at_least(_enemies, _min, _build), do: nil

  defp healing_threat(kit, vampires) do
    detail =
      [
        kit != [] && "#{names(kit)} (Heilung im Kit)",
        vampires != [] && "#{names(vampires)} (Lebensraub-Items)"
      ]
      |> Enum.filter(& &1)
      |> Enum.join(", ")

    %Threat{
      kind: :healing,
      title: "Heilung",
      detail: detail,
      champions: champion_names(kit ++ vampires),
      advice: "Anti-Heilung (Wundheilung) früh einplanen."
    }
  end

  defp hard_cc_threat(enemies) do
    %Threat{
      kind: :hard_cc,
      title: "Viel harte Kontrolle",
      detail: names(enemies),
      champions: champion_names(enemies),
      advice: "Zähigkeit (z. B. Merkurs Schuhe) oder Läuterung einplanen."
    }
  end

  defp frontline_threat(enemies) do
    %Threat{
      kind: :frontline,
      title: "Viel Frontline",
      detail: names(enemies),
      champions: champion_names(enemies),
      advice: "Durchdringung bzw. Schaden in % der Lebenspunkte einplanen."
    }
  end

  defp assassins_threat(enemies) do
    %Threat{
      kind: :assassins,
      title: "Assassinen",
      detail: names(enemies),
      champions: champion_names(enemies),
      advice:
        "Nicht allein an der Seite stehen; defensive Items (Stundenglas, Schutzengel) früher."
    }
  end

  defp stealth_threat(enemies) do
    %Threat{
      kind: :stealth,
      title: "Unsichtbarkeit",
      detail: names(enemies),
      champions: champion_names(enemies),
      advice: "Kontrollwards und Sweeper (Orakel-Linse) mitnehmen."
    }
  end

  # ---------------------------------------------------------------------------
  # 3. Wer ist gefüttert
  # ---------------------------------------------------------------------------

  @doc "Summe der Itempreise (Gesamtpreis laut Data Dragon; unbekannte Items zählen 0)."
  @spec item_gold([pos_integer()], map()) :: non_neg_integer()
  def item_gold(item_ids, items) do
    Enum.sum_by(item_ids, fn id ->
      case Map.get(items, id) do
        %{gold: gold} when is_integer(gold) and gold > 0 -> gold
        _ -> 0
      end
    end)
  end

  @doc "Stärke-Wert eines Spielers in Gold-Äquivalent (Formel siehe Moduldoku)."
  @spec strength(Player.t(), map()) :: non_neg_integer()
  def strength(%Player{} = player, items) do
    value =
      item_gold(player.items, items) + @level_value * player.level +
        @kill_value * player.kills + @assist_value * player.assists -
        @death_value * player.deaths

    max(value, 0)
  end

  @doc """
  Live-Werte je Gegner (`nil` bleibt `nil`) mit Status im Vergleich zum Ø aller Gegner mit
  Live-Daten (erst ab #{@min_live_enemies} solchen Gegnern, sonst `status: nil`).
  """
  @spec live_stats([Player.t() | nil], map()) :: [Live.t() | nil]
  def live_stats(players, items) do
    lives =
      Enum.map(players, fn
        nil ->
          nil

        %Player{} = p ->
          %Live{
            level: p.level,
            kills: p.kills,
            deaths: p.deaths,
            assists: p.assists,
            item_gold: item_gold(p.items, items),
            strength: strength(p, items)
          }
      end)

    known = Enum.reject(lives, &is_nil/1)

    if length(known) < @min_live_enemies do
      lives
    else
      avg = Enum.sum_by(known, & &1.strength) / length(known)

      Enum.map(lives, fn
        nil ->
          nil

        live ->
          %{live | relative: relative(live.strength, avg), status: status(live.strength, avg)}
      end)
    end
  end

  defp relative(_strength, avg) when avg == 0, do: 0
  defp relative(strength, avg), do: round((strength / avg - 1) * 100)

  defp status(_strength, avg) when avg == 0, do: :even

  defp status(strength, avg) do
    cond do
      strength >= avg * @fed_ratio and strength - avg >= @min_gap -> :fed
      strength <= avg * @behind_ratio and avg - strength >= @min_gap -> :behind
      true -> :even
    end
  end

  # Spectator-Gegner ↔ Live-Client-Gegner (über Champion-ID, sonst Anzeigename).
  defp live_players(enemies, %Snapshot{me: %Player{}, enemies: live_enemies}) do
    Enum.map(enemies, fn enemy ->
      Enum.find(live_enemies, &same_champion?(&1, enemy))
    end)
  end

  defp live_players(enemies, _snapshot), do: Enum.map(enemies, fn _ -> nil end)

  defp same_champion?(%Player{champion_id: id}, %{champion_id: id}) when is_binary(id), do: true

  defp same_champion?(%Player{champion_name: name}, %{champion_name: other})
       when is_binary(name) and is_binary(other),
       do: key(name) == key(other)

  defp same_champion?(_player, _enemy), do: false

  # ---------------------------------------------------------------------------
  # 4. Hinweise
  # ---------------------------------------------------------------------------

  @doc "Höchstens #{@max_tips} konkrete Hinweise (Reihenfolge siehe Moduldoku)."
  @spec tips(TeamDamage.t(), [Enemy.t()], [Threat.t()]) :: [String.t()]
  def tips(%TeamDamage{} = damage, enemies, threats) do
    {damage_tip, mentioned} = damage_tip(damage, enemies)
    fed = Enum.filter(enemies, &(fed?(&1) and &1 not in mentioned))

    fed_tip =
      if fed != [] do
        verb = if length(fed) == 1, do: "ist", else: "sind"
        "#{names(fed)} #{verb} gefüttert → nicht allein kämpfen, auf das Team warten."
      end

    threat_tips = Enum.map(threats, &"#{&1.title} (#{names(&1.champions)}) → #{&1.advice}")

    [damage_tip, fed_tip | threat_tips]
    |> Enum.reject(&is_nil/1)
    |> Enum.take(@max_tips)
  end

  defp damage_tip(%TeamDamage{known: known}, _enemies) when known < @min_known_enemies,
    do: {nil, []}

  defp damage_tip(%TeamDamage{physical: p, magic: m}, enemies) do
    cond do
      p >= @main_share ->
        main_damage_tip(:physical, p, enemies)

      m >= @main_share ->
        main_damage_tip(:magic, m, enemies)

      p >= @mixed_share and m >= @mixed_share ->
        {"Gemischter Schaden (#{pct(p)} körperlich, #{pct(m)} magisch) → Lebenspunkte und " <>
           "beide Resistenzen statt nur einer.", []}

      true ->
        {nil, []}
    end
  end

  defp main_damage_tip(kind, share, enemies) do
    fed = Enum.filter(enemies, &(fed?(&1) and damage_kind(&1.damage) == kind))
    fed_part = if fed != [], do: ", #{names(fed)} gefüttert", else: ""

    {label, resist, other} =
      case kind do
        :physical -> {"körperlicher", "Rüstung", "Magieresistenz"}
        :magic -> {"magischer", "Magieresistenz", "Rüstung"}
      end

    rest = if share >= @strong_share, do: "; reine #{other} lohnt hier kaum", else: ""

    {"#{pct(share)} #{label} Schaden#{fed_part} → #{resist} früh einplanen#{rest}.", fed}
  end

  defp fed?(%Enemy{live: %Live{status: :fed}}), do: true
  defp fed?(_enemy), do: false

  # ---------------------------------------------------------------------------

  defp key(name), do: name |> String.trim() |> String.downcase()

  defp pct(share), do: "#{round(share * 100)} %"

  defp champion_names(enemies), do: Enum.map(enemies, & &1.champion_name)

  defp names(list) do
    list
    |> Enum.map(fn
      %{champion_name: name} -> name
      name when is_binary(name) -> name
    end)
    |> case do
      [] -> ""
      [single] -> single
      many -> Enum.join(Enum.drop(many, -1), ", ") <> " und " <> List.last(many)
    end
  end
end
