defmodule ElixirLolCode.Adapters.RiotFake do
  @moduledoc """
  Fake-Adapter für Tests. Liefert Fixtures aus `test/support/fixtures/riot/*.json`.

  Fehler werden über die Eingabe gesteuert (funktioniert prozessübergreifend,
  z. B. aus einem LiveView-Prozess):

    * gameName `"Missing"` → `{:error, :not_found}`
    * gameName `"Limited"` → `{:error, :rate_limited}`
    * gameName `"Broken"`  → `{:error, {:http_error, 500}}`

  Jede andere Riot-ID liefert `account.json` mit dem angefragten gameName/tagLine.

  `match_ids_page/3` blättert über `match_ids_<puuid>.json`, sonst `match_ids.json`
  (`start`/`count`); mit `queue` werden nur IDs geliefert, deren Match-Fixture diese
  `queueId` hat. Für die Gegner-Steckbriefe gibt es eigene Listen für
  `PUUID-RANK-BROKEN` (Zed Mid) und `PUUID-ENEMY-JGL` (Wukong Jungle), Matches
  `EUW1_7100000001..06` (neuestes zuerst, 5 Siege, dann 1 Niederlage).
  `"PUUID-MASTERY-BROKEN"` → `{:error, :rate_limited}`.
  `timeline/2` liest `timeline_<id>.json`, sonst `{:error, :not_found}`.
  PUUID `"PUUID-IDS-BROKEN"` → `match_ids_page` `{:http_error, 500}`.

  Rangliste: `league_entries_by_tier/4` liest `league_tier_<TIER>_<DIVISION>_<page>.json`,
  sonst `[]` (= hinter der letzten Seite, wie bei Riot). Tier `"LIMITED"` →
  `{:error, :rate_limited}`, Tier `"BROKEN"` → `{:http_error, 500}`.

  Live-Spiel:

    * `active_game/2` liest `active_game_<puuid>.json`, sonst `{:error, :not_found}`
      (= nicht im Spiel). gameName `"Offline"` → PUUID `"PUUID-OFFLINE"` (nicht im Spiel),
      gameName `"LiveLimited"` → PUUID `"PUUID-LIVE-LIMITED"` (`active_game` → `:rate_limited`).
    * `champion_masteries_top/3` liefert die ersten `count` Einträge aus
      `champion_masteries.json` (mit der angefragten PUUID).
    * `champion_mastery_by_champion/3` liefert den Eintrag mit der `championId` aus
      `champion_masteries.json` (mit der angefragten PUUID), sonst `{:error, :not_found}`
      (= Champion nie gespielt).
    * PUUID `"PUUID-RANK-BROKEN"` → league-v4 `{:http_error, 500}`,
      `"PUUID-UNRANKED"` → `[]`, `"PUUID-MASTERY-BROKEN"` → Mastery `{:http_error, 500}`
      (beide Mastery-Abfragen).
  """

  @behaviour ElixirLolCode.Ports.RiotApi

  @fixtures_dir Path.expand("fixtures/riot", __DIR__)

  @impl true
  def account_by_riot_id("Missing", _tag_line, _region), do: {:error, :not_found}
  def account_by_riot_id("Limited", _tag_line, _region), do: {:error, :rate_limited}
  def account_by_riot_id("Broken", _tag_line, _region), do: {:error, {:http_error, 500}}

  def account_by_riot_id("Offline", tag_line, _region),
    do: {:ok, %{"puuid" => "PUUID-OFFLINE", "gameName" => "Offline", "tagLine" => tag_line}}

  def account_by_riot_id("LiveLimited", tag_line, _region),
    do:
      {:ok,
       %{"puuid" => "PUUID-LIVE-LIMITED", "gameName" => "LiveLimited", "tagLine" => tag_line}}

  def account_by_riot_id(game_name, tag_line, _region) do
    with {:ok, account} <- fixture("account.json") do
      {:ok, Map.merge(account, %{"gameName" => game_name, "tagLine" => tag_line})}
    end
  end

  @impl true
  def summoner_by_puuid(_puuid, _platform), do: fixture("summoner.json")

  @impl true
  def league_entries_by_puuid("PUUID-RANK-BROKEN", _platform), do: {:error, {:http_error, 500}}
  def league_entries_by_puuid("PUUID-UNRANKED", _platform), do: {:ok, []}
  def league_entries_by_puuid(_puuid, _platform), do: fixture("league_entries.json")

  @impl true
  def league_entries_by_tier(_platform, "LIMITED", _division, _page), do: {:error, :rate_limited}

  def league_entries_by_tier(_platform, "BROKEN", _division, _page),
    do: {:error, {:http_error, 500}}

  def league_entries_by_tier(_platform, tier, division, page) do
    case fixture("league_tier_#{tier}_#{division}_#{page}.json") do
      {:error, :not_found} -> {:ok, []}
      found -> found
    end
  end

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

  @impl true
  def match_ids_page("PUUID-MASTERY-BROKEN", _region, _page_opts), do: {:error, :rate_limited}
  def match_ids_page("PUUID-IDS-BROKEN", _region, _page_opts), do: {:error, {:http_error, 500}}

  def match_ids_page(puuid, _region, page_opts) do
    start = Map.get(page_opts, :start, 0)
    count = Map.get(page_opts, :count, 20)
    queue = Map.get(page_opts, :queue)

    with {:ok, ids} <- match_ids_fixture(puuid) do
      {:ok, ids |> Enum.filter(&in_queue?(&1, queue)) |> Enum.drop(start) |> Enum.take(count)}
    end
  end

  defp match_ids_fixture(puuid) do
    case fixture("match_ids_#{puuid}.json") do
      {:error, :not_found} -> fixture("match_ids.json")
      found -> found
    end
  end

  defp in_queue?(_match_id, nil), do: true

  defp in_queue?(match_id, queue) do
    match?({:ok, %{"info" => %{"queueId" => ^queue}}}, match(match_id, nil))
  end

  @impl true
  def timeline(match_id, _region), do: fixture("timeline_#{match_id}.json")

  @impl true
  def active_game("PUUID-LIVE-LIMITED", _platform), do: {:error, :rate_limited}
  def active_game(puuid, _platform), do: fixture("active_game_#{puuid}.json")

  @impl true
  def champion_masteries_top("PUUID-MASTERY-BROKEN", _platform, _count),
    do: {:error, {:http_error, 500}}

  def champion_masteries_top(puuid, _platform, count) do
    with {:ok, masteries} <- fixture("champion_masteries.json") do
      {:ok, masteries |> Enum.take(count) |> Enum.map(&Map.put(&1, "puuid", puuid))}
    end
  end

  @impl true
  def champion_mastery_by_champion("PUUID-MASTERY-BROKEN", _platform, _champion_key),
    do: {:error, {:http_error, 500}}

  def champion_mastery_by_champion(puuid, _platform, champion_key) do
    with {:ok, masteries} <- fixture("champion_masteries.json") do
      case Enum.find(masteries, &(&1["championId"] == champion_key)) do
        nil -> {:error, :not_found}
        mastery -> {:ok, Map.put(mastery, "puuid", puuid)}
      end
    end
  end
end
