defmodule ElixirLolCode.Meta do
  @moduledoc """
  Imperative Shell: Lese-API der Meta-Daten (Silber/Gold, vom Meta-Crawler gefüllt) für alle
  Features. Liest den `MetaStore`, übergibt an `Meta.Read.Core` und cacht das Ergebnis kurz.

  - `champion/2` – Winrate, Pick-Anteil, KDA, Schadensanteile eines Champions in einer Rolle
    (auch als „Stärke im aktuellen Patch“, `champion_strength/2`)
  - `matchup/3` – Lane-Duell: Winrate und Ø-Gold/CS/XP-Diff @10/@15
  - `matchups_against/2` – alle Lane-Duelle gegen einen Champion (Konter)
  - `builds/3` – Item-Kerne, erstes Item, Keystone, Zauber, Skill-Reihenfolge
    (Option `opponent`: Kern/Keystone gegen diesen Lane-Gegner)
  - `damage_profiles/0` – Schadensprofile aller Champions über alle Rollen

  `role` ist eine `teamPosition` (`"MIDDLE"` …) oder `nil` (= meistgespielte Rolle).
  Ohne Meta-Daten liefern alle Funktionen `nil` bzw. `%{}` – die Features verhalten sich
  dann wie ohne Meta. Fehler beim Lesen (z. B. Datenbank nicht bereit) werden geloggt und
  wie „keine Daten“ behandelt.

  Mischen mit eigenen Werten: `Meta.Blend.Core` (pur, von den Feature-Cores genutzt).

  ## Cache

  Jedes Ergebnis wird `:meta_cache_ttl_ms` (Default 5 Minuten) in `Meta.Cache` (ETS)
  gehalten. Begründung: Die Live-Seite fragt pro Aktualisierung mehrere Werte ab
  (Matchup-Karte, Gegner-Team, Steckbriefe, Item-Empfehlung) und `damage_profiles/0` liest
  ALLE Champion-Zeilen der beiden jüngsten Patches (einige Tausend). Der Crawler fügt etwa
  1.500 Spiele pro Stunde hinzu – nach 5 Minuten fehlen also höchstens ~ 125 Spiele, was
  keine Anzeige spürbar ändert. Eine Invalidierung über `patch_summary/0` würde
  bei jedem Aufruf selbst eine Abfrage über alle gezählten Match-IDs kosten.

  Gemessen (Core, ohne Store): `damage_shares` über 2.040 Zeilen (170 Champions × 3 Rollen
  × 2 Patches × 2 Ligen) ~ 5,5 ms, `champion` ~ 0,04 ms. Teuer ist also vor allem das Lesen
  der Zeilen aus SQLite (jede Abfrage plus `patch_summary/0`), das der Cache einspart.
  """

  require Logger

  alias ElixirLolCode.Meta.{BuildsView, Cache, ChampionView, DamageShare, MatchupView}
  alias ElixirLolCode.Meta.Read.Core
  alias ElixirLolCode.Ports.MetaStore

  @default_ttl_ms :timer.minutes(5)

  @doc "Meta-Werte eines Champions in `role` (siehe `Meta.ChampionView`) oder `nil`."
  @spec champion(String.t() | nil, String.t() | nil) :: ChampionView.t() | nil
  def champion(champion, role \\ nil)

  def champion(champion, role) when is_binary(champion) and champion != "" do
    cached({:champion, String.downcase(champion), role}, fn ->
      summary = summary()

      rows =
        read(
          :champion_stats,
          summary,
          fn ids, patches ->
            for id <- ids, do: [champion: id, tiers: Core.tiers(), patches: patches]
          end,
          champion
        )

      Core.champion(summary, rows, champion, role)
    end)
  end

  def champion(_champion, _role), do: nil

  @doc """
  Stärke im aktuellen Patch: `champion/2` (Winrate, Pick-Anteil, `strength`); gibt es in
  `role` keine Daten, die meistgespielte Rolle.
  """
  @spec champion_strength(String.t() | nil, String.t() | nil) :: ChampionView.t() | nil
  def champion_strength(champion, role \\ nil),
    do: champion(champion, role) || (role && champion(champion, nil))

  @doc "Meta-Werte des Lane-Duells `champion` gegen `opponent` (siehe `Meta.MatchupView`) oder `nil`."
  @spec matchup(String.t() | nil, String.t() | nil, String.t() | nil) :: MatchupView.t() | nil
  def matchup(champion, role, opponent)
      when is_binary(champion) and champion != "" and is_binary(opponent) and opponent != "" do
    key = {:matchup, String.downcase(champion), role, String.downcase(opponent)}

    cached(key, fn ->
      summary = summary()

      rows =
        read(
          :matchup_stats,
          summary,
          fn ids, patches ->
            for id <- ids, do: [champion: id, tiers: Core.tiers(), patches: patches]
          end,
          champion
        )

      Core.matchup(summary, rows, champion, role, opponent)
    end)
  end

  def matchup(_champion, _role, _opponent), do: nil

  @doc """
  Alle Meta-Lane-Duelle gegen `opponent` in `role` (je Champion ein `Meta.MatchupView`,
  meiste Spiele zuerst) – Grundlage für Konter-Listen. Ohne Rolle oder Daten `[]`.
  """
  @spec matchups_against(String.t() | nil, String.t() | nil) :: [MatchupView.t()]
  def matchups_against(opponent, role)
      when is_binary(opponent) and opponent != "" and is_binary(role) and role != "" do
    cached({:matchups_against, String.downcase(opponent), role}, fn ->
      summary = summary()

      rows =
        read(
          :matchup_stats,
          summary,
          fn ids, patches ->
            for id <- ids, do: [opponent: id, role: role, tiers: Core.tiers(), patches: patches]
          end,
          opponent
        )

      Core.matchups_against(summary, rows, opponent, role)
    end)
  end

  def matchups_against(_opponent, _role), do: []

  @doc """
  Meta-Builds eines Champions in `role` (siehe `Meta.BuildsView`) oder `nil`.
  Option `opponent`: zusätzlich Kern/Keystone gegen diesen Lane-Gegner.
  """
  @spec builds(String.t() | nil, String.t() | nil, keyword()) :: BuildsView.t() | nil
  def builds(champion, role, opts \\ [])

  def builds(champion, role, opts) when is_binary(champion) and champion != "" do
    opponent = if opts[:opponent] in [nil, ""], do: nil, else: opts[:opponent]
    key = {:builds, String.downcase(champion), role, opponent && String.downcase(opponent)}

    cached(key, fn ->
      summary = summary()
      opponents = if opponent, do: ["" | Core.store_ids(opponent)], else: [""]

      rows =
        read(
          :build_stats,
          summary,
          fn ids, patches ->
            for id <- ids, opp <- opponents do
              [champion: id, opponent: opp, tiers: Core.tiers(), patches: patches]
            end
          end,
          champion
        )

      Core.builds(summary, rows, champion, role, opponent)
    end)
  end

  def builds(_champion, _role, _opts), do: nil

  @doc """
  Meta-Schadensprofile aller Champions über alle Rollen (Schlüssel: Champion-ID in
  Kleinbuchstaben, siehe `Meta.DamageShare`). `%{}` ohne Daten.
  """
  @spec damage_profiles() :: %{optional(String.t()) => DamageShare.t()}
  def damage_profiles do
    cached(:damage_profiles, fn ->
      summary = summary()

      case Core.query_patches(summary) do
        [] ->
          %{}

        patches ->
          rows = safe([], fn -> store().champion_stats(tiers: Core.tiers(), patches: patches) end)
          Core.damage_shares(summary, rows)
      end
    end)
  end

  @doc "Leert den Lese-Cache (Tests, nach manuellen Änderungen am Store)."
  @spec clear_cache() :: :ok
  defdelegate clear_cache(), to: Cache, as: :clear

  # -- intern ---------------------------------------------------------------

  # Liest `table` für alle Schreibweisen von `champion`; `filters_fun.(ids, patches)`
  # liefert die Filter (je einer Store-Abfrage).
  defp read(table, summary, filters_fun, champion) do
    case Core.query_patches(summary) do
      [] ->
        []

      patches ->
        champion
        |> Core.store_ids()
        |> filters_fun.(patches)
        |> Enum.flat_map(fn filter -> safe([], fn -> apply(store(), table, [filter]) end) end)
    end
  end

  defp summary, do: safe([], fn -> store().patch_summary() end)

  defp store, do: MetaStore.impl()

  defp cached(key, fun) do
    ttl = Application.get_env(:elixir_lol_code, :meta_cache_ttl_ms, @default_ttl_ms)
    Cache.fetch({__MODULE__, store(), key}, ttl, fun)
  end

  defp safe(default, fun) do
    fun.()
  rescue
    error ->
      Logger.warning("Meta: reading the meta store failed: #{Exception.message(error)}")
      default
  end
end
