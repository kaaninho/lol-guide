defmodule ElixirLolCode.Adapters.RiotFake do
  @moduledoc """
  Fake-Adapter für Tests. Liefert Fixtures aus `test/support/fixtures/riot/*.json`.

  Fehler werden über die Eingabe gesteuert (funktioniert prozessübergreifend,
  z. B. aus einem LiveView-Prozess):

    * gameName `"Missing"` → `{:error, :not_found}`
    * gameName `"Limited"` → `{:error, :rate_limited}`
    * gameName `"Broken"`  → `{:error, {:http_error, 500}}`

  Jede andere Riot-ID liefert `account.json` mit dem angefragten gameName/tagLine.
  """

  @behaviour ElixirLolCode.Ports.RiotApi

  @fixtures_dir Path.expand("fixtures/riot", __DIR__)

  @impl true
  def account_by_riot_id("Missing", _tag_line, _region), do: {:error, :not_found}
  def account_by_riot_id("Limited", _tag_line, _region), do: {:error, :rate_limited}
  def account_by_riot_id("Broken", _tag_line, _region), do: {:error, {:http_error, 500}}

  def account_by_riot_id(game_name, tag_line, _region) do
    with {:ok, account} <- fixture("account.json") do
      {:ok, Map.merge(account, %{"gameName" => game_name, "tagLine" => tag_line})}
    end
  end

  @impl true
  def summoner_by_puuid(_puuid, _platform), do: fixture("summoner.json")

  @impl true
  def league_entries_by_puuid(_puuid, _platform), do: fixture("league_entries.json")

  @impl true
  def match_ids_by_puuid(_puuid, _region, count) do
    with {:ok, ids} <- fixture("match_ids.json") do
      {:ok, Enum.take(ids, count)}
    end
  end

  @impl true
  def match(match_id, _region), do: fixture("match_#{match_id}.json")

  @doc "Liest eine Fixture-Datei als dekodiertes JSON."
  def fixture(name) do
    case File.read(Path.join(@fixtures_dir, name)) do
      {:ok, body} -> {:ok, Jason.decode!(body)}
      {:error, :enoent} -> {:error, :not_found}
    end
  end

  # VERTRAG – Implementierung: Sync-Agent
  @impl true
  def match_ids_page(_puuid, _region, _page_opts), do: raise("not implemented")

  @impl true
  def timeline(_match_id, _region), do: raise("not implemented")
end
