defmodule ElixirLolCode.Profiles.Core do
  @moduledoc """
  Functional Core für Beschwörer-Profile. Nur reine Funktionen.

  VERTRAG (Signaturen nicht ändern, Shell und Web verlassen sich darauf).
  Die Implementierungen sind noch Platzhalter.
  """

  alias ElixirLolCode.Profiles.{MatchSummary, Profile, RankedEntry, Stats}

  @doc "Unterstützte Plattformen, z. B. [\"euw1\", \"eun1\", \"na1\", ...]."
  @spec platforms() :: [String.t()]
  def platforms, do: raise("not implemented")

  @doc ~s|Parst "Name#TAG" (Leerzeichen um # erlaubt, Name 3-16, Tag 2-5 Zeichen).|
  @spec parse_riot_id(String.t()) :: {:ok, {String.t(), String.t()}} | {:error, :invalid_riot_id}
  def parse_riot_id(_input), do: raise("not implemented")

  @doc ~s|Plattform → Routing-Region, z. B. "euw1" → "europe".|
  @spec region_for_platform(String.t()) :: {:ok, String.t()} | {:error, :invalid_platform}
  def region_for_platform(_platform), do: raise("not implemented")

  @doc "Rohe league-v4-Einträge → RankedEntries, sortiert Solo/Duo vor Flex vor Rest."
  @spec to_ranked_entries([map()]) :: [RankedEntry.t()]
  def to_ranked_entries(_raw_entries), do: raise("not implemented")

  @doc """
  Rohes match-v5-Match → MatchSummary aus Sicht von `puuid`.
  `{:error, :participant_not_found}` wenn puuid nicht im Match ist.
  """
  @spec to_match_summary(map(), String.t()) ::
          {:ok, MatchSummary.t()} | {:error, :participant_not_found}
  def to_match_summary(_raw_match, _puuid), do: raise("not implemented")

  @doc "KDA = (K + A) / max(D, 1), auf 2 Stellen gerundet."
  @spec kda(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: float()
  def kda(_kills, _deaths, _assists), do: raise("not implemented")

  @doc "Aggregiert Matches (Remakes ignoriert). top_champions: max. 3, nach Spielen absteigend."
  @spec stats([MatchSummary.t()]) :: Stats.t()
  def stats(_matches), do: raise("not implemented")

  @doc """
  Baut das Profil aus rohen Daten. `raw_matches` in beliebiger Reihenfolge;
  Ergebnis-Matches sind nach `ended_at` absteigend sortiert, Matches ohne den
  Spieler werden verworfen.
  """
  @spec build_profile(%{
          platform: String.t(),
          account: map(),
          summoner: map() | nil,
          league_entries: [map()],
          raw_matches: [map()]
        }) :: Profile.t()
  def build_profile(_input), do: raise("not implemented")
end
