defmodule ElixirLolCode.ChampSelect.Draft do
  @moduledoc """
  Functional Core: kleiner, erklärbarer Zu-/Abschlag auf Pick-Vorschläge aus der Draft-Lage
  (eigenes Team + sichtbare Gegner-Picks). Keine IO – Schadensprofile (`Meta.damage_profiles/0`)
  und Champion-Klassen (Data-Dragon-Tags, `StaticData.champions/1`) kommen als Argumente.

  Das Matchup soll den Rang bestimmen; die Draft-Lage schiebt nur nach: jede Regel bringt
  wenige Punkte (Prozentpunkte auf den Pick-Score), die Summe ist auf ±#{4} gedeckelt.

  ## Schadensart eines Champions

  Meta-Schadensprofil ab #{30} Spielen: ≥ #{60} % körperlich → AD, ≥ #{60} % magisch → AP,
  sonst gemischt. Ohne Profil Riots Einstufung `info.attack`/`info.magic` (höher gewinnt,
  Gleichstand = gemischt); ohne beides unbekannt.

  ## Regeln (Verbündete = gepickte ODER gehoverte Mitspieler, ohne dich)

  | Regel | Bedingung | Punkte |
  |---|---|---|
  | Schadensmix | ≥ #{2} Verbündete mit bekannter Schadensart, alle AD (bzw. alle AP), Kandidat AP (bzw. AD) | +#{3} |
  | Einseitig | ≥ #{3} Verbündete, alle AD (bzw. AP), Kandidat ebenso | −#{2} |
  | Frontline | ≥ #{3} Verbündete, keiner mit Tag `Tank`, Kandidat hat Tag `Tank` | +#{2} |
  | Engage/CC | ≥ #{3} Verbündete, keiner aus `EnemyTeam.Core.hard_cc_champions/0`, Kandidat schon | +#{2} |
  | Gegner-Tanks | ≥ #{2} Gegner mit Haupt-Tag `Tank`, Kandidat aus `tank_shredders/0` (Prozent-/True-Damage) | +#{2} |
  | Gegner-Assassinen | ≥ #{2} Gegner mit Haupt-Tag `Assassin`, Kandidat mit Haupt-Tag `Tank`/`Fighter` | +#{1} |

  Frontline und CC erst ab #{3} sichtbaren Verbündeten – davor kann der Rest des Teams
  das noch liefern. Heiler im Gegnerteam ändern den Pick nicht (Antwort ist Anti-Heilung
  im Build, siehe Item-Empfehlung).
  """

  alias ElixirLolCode.ChampSelect.{DraftBonus, Session}
  alias ElixirLolCode.EnemyTeam.Core, as: EnemyTeam
  alias ElixirLolCode.Meta.DamageShare

  # Schadensprofil: Mindest-Meta-Spiele und Anteil für „überwiegend“.
  @profile_min_games 30
  @main_share 0.6
  # Schadensmix: Mindestzahl Verbündete mit bekannter Schadensart, Zuschlag.
  @min_allies_damage 2
  @damage_bonus 3
  # Einseitiger Schaden: ab so vielen Verbündeten, Abschlag.
  @min_allies_one_sided 3
  @one_sided_malus 2
  # Frontline/CC: ab so vielen sichtbaren Verbündeten, Zuschläge.
  @min_allies_roles 3
  @frontline_bonus 2
  @cc_bonus 2
  # Gegner-Tanks: Mindestzahl, Zuschlag für Prozent-/True-Damage-Champions.
  @min_enemy_tanks 2
  @tank_shred_bonus 2
  # Gegner-Assassinen: Mindestzahl, Zuschlag für zähe Champions.
  @min_enemy_assassins 2
  @sturdy_bonus 1
  # Deckel der Summe (Prozentpunkte).
  @cap 4

  # Champions mit Prozent-Lebens- oder True-Damage, die gegen Tanks aufblühen (Data-Dragon-IDs).
  @tank_shredders ~w(Azir Belveth Brand Camille Cassiopeia Darius Fiora Gwen Kayle Kindred KogMaw
                     Lillia Olaf Senna Trundle Varus Vayne Viego Vladimir)

  @type damage :: :ad | :ap | :mixed | nil

  @type context :: %{
          allies: [String.t()],
          enemies: [String.t()],
          ally_damage: [damage()],
          ally_tank?: boolean(),
          ally_cc?: boolean(),
          enemy_tanks: [String.t()],
          enemy_assassins: [String.t()],
          profiles: %{optional(String.t()) => DamageShare.t()},
          champions: %{optional(String.t()) => map()},
          names: %{optional(String.t()) => String.t()}
        }

  @doc "Gewichte und Schwellen (für Anzeige und Tests)."
  @spec params() :: map()
  def params do
    %{
      profile_min_games: @profile_min_games,
      main_share: @main_share,
      min_allies_damage: @min_allies_damage,
      damage_bonus: @damage_bonus,
      min_allies_one_sided: @min_allies_one_sided,
      one_sided_malus: @one_sided_malus,
      min_allies_roles: @min_allies_roles,
      frontline_bonus: @frontline_bonus,
      cc_bonus: @cc_bonus,
      min_enemy_tanks: @min_enemy_tanks,
      tank_shred_bonus: @tank_shred_bonus,
      min_enemy_assassins: @min_enemy_assassins,
      sturdy_bonus: @sturdy_bonus,
      cap: @cap
    }
  end

  @doc "Champions mit Prozent-Lebens- bzw. True-Damage (Data-Dragon-IDs)."
  @spec tank_shredders() :: [String.t()]
  def tank_shredders, do: @tank_shredders

  @doc """
  Draft-Lage aus der Session. `data`: `profiles` (`Meta.damage_profiles/0`, Schlüssel klein),
  `champions` (`StaticData.champions/1`, Data-Dragon-ID → `%{name, tags, attack, magic}`),
  optional `names` (Anzeigenamen).
  """
  @spec context(Session.t(), map()) :: context()
  def context(%Session{} = session, data) do
    champions = data |> Map.get(:champions, %{}) |> Map.new(fn {id, c} -> {key(id), c} end)
    profiles = Map.get(data, :profiles, %{})
    allies = for ally <- session.allies, id = ally.champion || ally.intent, do: id
    enemies = Enum.map(session.enemies, & &1.champion)

    base = %{
      allies: allies,
      enemies: enemies,
      profiles: profiles,
      champions: champions,
      names: Map.get(data, :names, %{})
    }

    hard_cc = MapSet.new(EnemyTeam.hard_cc_champions(), &key/1)

    Map.merge(base, %{
      ally_damage: allies |> Enum.map(&damage(base, &1)) |> Enum.reject(&is_nil/1),
      ally_tank?: Enum.any?(allies, &("Tank" in tags(base, &1))),
      ally_cc?: Enum.any?(allies, &MapSet.member?(hard_cc, key(&1))),
      enemy_tanks: Enum.filter(enemies, &(List.first(tags(base, &1)) == "Tank")),
      enemy_assassins: Enum.filter(enemies, &(List.first(tags(base, &1)) == "Assassin"))
    })
  end

  @doc """
  Zu-/Abschlag für `champion` in der Draft-Lage `context` (siehe Moduldoku): `DraftBonus` mit
  gedeckelter Summe und je Regel einem Begründungssatz („… (+3)“), größter Betrag zuerst.
  Ohne Kontext (`nil`) kein Zuschlag.
  """
  @spec bonus(context() | nil, String.t()) :: DraftBonus.t()
  def bonus(nil, _champion), do: %DraftBonus{}

  def bonus(context, champion) do
    reasons =
      [
        damage_mix(context, champion),
        one_sided(context, champion),
        frontline(context, champion),
        crowd_control(context, champion),
        tank_shred(context, champion),
        sturdy(context, champion)
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.sort_by(&{-abs(&1.points), -&1.points})

    raw = reasons |> Enum.map(& &1.points) |> Enum.sum()
    points = raw |> max(-@cap) |> min(@cap)

    %DraftBonus{points: points, raw: raw, capped?: points != raw, reasons: reasons}
  end

  @doc """
  Schadensart eines Champions in `context` (siehe Moduldoku): `:ad | :ap | :mixed | nil`.
  """
  @spec damage(map(), String.t()) :: damage()
  def damage(context, champion) do
    case Map.get(context.profiles, key(champion)) do
      %DamageShare{games: games} = share when games >= @profile_min_games ->
        cond do
          share.physical >= @main_share -> :ad
          share.magic >= @main_share -> :ap
          true -> :mixed
        end

      _none ->
        case Map.get(context.champions, key(champion)) do
          %{attack: attack, magic: magic} when attack > magic -> :ad
          %{attack: attack, magic: magic} when magic > attack -> :ap
          %{attack: same, magic: same} when same > 0 -> :mixed
          _ -> nil
        end
    end
  end

  # ---------------------------------------------------------------------------
  # Regeln
  # ---------------------------------------------------------------------------

  defp damage_mix(%{ally_damage: types} = context, champion)
       when length(types) >= @min_allies_damage do
    case {Enum.uniq(types), damage(context, champion)} do
      {[:ad], :ap} ->
        reason(
          :damage_mix,
          @damage_bonus,
          "Dein Team hat bisher nur AD-Schaden – #{name(context, champion)} bringt Magieschaden"
        )

      {[:ap], :ad} ->
        reason(
          :damage_mix,
          @damage_bonus,
          "Dein Team hat bisher nur Magieschaden – #{name(context, champion)} bringt AD-Schaden"
        )

      _ ->
        nil
    end
  end

  defp damage_mix(_context, _champion), do: nil

  defp one_sided(%{ally_damage: types} = context, champion)
       when length(types) >= @min_allies_one_sided do
    case {Enum.uniq(types), damage(context, champion)} do
      {[type], type} when type in [:ad, :ap] ->
        {label, stat} =
          if type == :ad, do: {"AD", "Rüstung"}, else: {"Magieschaden", "Magieresistenz"}

        reason(
          :one_sided,
          -@one_sided_malus,
          "Mit #{name(context, champion)} macht dein Team nur #{label} – die Gegner kaufen einfach #{stat}"
        )

      _ ->
        nil
    end
  end

  defp one_sided(_context, _champion), do: nil

  defp frontline(%{allies: allies, ally_tank?: false} = context, champion)
       when length(allies) >= @min_allies_roles do
    if "Tank" in tags(context, champion) do
      reason(
        :frontline,
        @frontline_bonus,
        "Deinem Team fehlt noch eine Frontline – #{name(context, champion)} kann vorne stehen"
      )
    end
  end

  defp frontline(_context, _champion), do: nil

  defp crowd_control(%{allies: allies, ally_cc?: false} = context, champion)
       when length(allies) >= @min_allies_roles do
    if Enum.any?(EnemyTeam.hard_cc_champions(), &(key(&1) == key(champion))) do
      reason(
        :crowd_control,
        @cc_bonus,
        "Deinem Team fehlt harte Kontrolle – #{name(context, champion)} bringt Engage/CC"
      )
    end
  end

  defp crowd_control(_context, _champion), do: nil

  defp tank_shred(%{enemy_tanks: tanks} = context, champion)
       when length(tanks) >= @min_enemy_tanks do
    if Enum.any?(@tank_shredders, &(key(&1) == key(champion))) do
      reason(
        :tank_shred,
        @tank_shred_bonus,
        "Gegner haben #{length(tanks)} Tanks (#{names(context, tanks)}) – " <>
          "#{name(context, champion)} macht Prozent-/True-Damage"
      )
    end
  end

  defp tank_shred(_context, _champion), do: nil

  defp sturdy(%{enemy_assassins: assassins} = context, champion)
       when length(assassins) >= @min_enemy_assassins do
    if List.first(tags(context, champion)) in ["Tank", "Fighter"] do
      reason(
        :sturdy,
        @sturdy_bonus,
        "Gegner haben #{length(assassins)} Assassinen (#{names(context, assassins)}) – " <>
          "#{name(context, champion)} ist schwer zu bursten"
      )
    end
  end

  defp sturdy(_context, _champion), do: nil

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  defp reason(kind, points, text),
    do: %{kind: kind, points: points, text: "#{text} (#{signed(points)})"}

  defp signed(points) when points > 0, do: "+#{points}"
  defp signed(points), do: "−#{-points}"

  defp tags(context, champion) do
    case Map.get(context.champions, key(champion)) do
      %{tags: tags} when is_list(tags) -> tags
      _ -> []
    end
  end

  defp name(context, champion) do
    case Map.get(context.champions, key(champion)) do
      %{name: name} when is_binary(name) -> name
      _ -> Map.get(context.names, champion, champion)
    end
  end

  defp names(context, champions), do: Enum.map_join(champions, ", ", &name(context, &1))

  defp key(name), do: String.downcase(name)
end
