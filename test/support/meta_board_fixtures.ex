defmodule ElixirLolCode.MetaBoardFixtures do
  @moduledoc """
  Hilfen für MetaBoard-Tests: baut `Meta.*Stat`-Zeilen und befüllt den
  `MetaStoreMemory` über `ingest/1` mit selbstgebauten `Increment`s.

  Zähler dürfen größer als 1 sein (ein Increment steht dann für viele Spiele); die
  „gezählten Spiele“ (`patch_summary/0`) erhöht nur `count_matches/3`.
  """

  alias ElixirLolCode.Adapters.MetaStoreMemory
  alias ElixirLolCode.Meta.{BuildStat, ChampionStat, Increment, MatchupStat}

  @doc "Champion-Zeile; `games`/`wins` plus beliebige weitere Zähler."
  def champion_stat(champion, role, attrs \\ []) do
    struct!(
      %ChampionStat{patch: "16.24", tier: "GOLD", champion: champion, role: role},
      attrs
    )
  end

  @doc "Matchup-Zeile `champion` gegen `opponent`."
  def matchup_stat(champion, role, opponent, attrs \\ []) do
    struct!(
      %MatchupStat{
        patch: "16.24",
        tier: "GOLD",
        champion: champion,
        role: role,
        opponent: opponent
      },
      attrs
    )
  end

  @doc "Build-Zeile."
  def build_stat(champion, role, kind, key, attrs \\ []) do
    struct!(
      %BuildStat{
        patch: "16.24",
        tier: "GOLD",
        champion: champion,
        role: role,
        kind: kind,
        key: key
      },
      attrs
    )
  end

  @doc """
  Zählt ein Increment mit den übergebenen Zeilen (`patch`/`tier` der Zeilen werden auf
  die des Increments gesetzt).
  """
  def ingest(patch, tier, rows) do
    rows = Enum.map(rows, &%{&1 | patch: patch, tier: tier})

    :ok =
      MetaStoreMemory.ingest(%Increment{
        match_id: "META_#{System.unique_integer([:positive, :monotonic])}",
        patch: patch,
        tier: tier,
        champion_stats: Enum.filter(rows, &match?(%ChampionStat{}, &1)),
        matchups: Enum.filter(rows, &match?(%MatchupStat{}, &1)),
        builds: Enum.filter(rows, &match?(%BuildStat{}, &1))
      })
  end

  @doc "Zählt `n` leere Spiele in `{patch, tier}` (nur für `patch_summary/0`)."
  def count_matches(patch, tier, n) do
    for _ <- 1..n//1, do: ingest(patch, tier, [])
    :ok
  end
end
