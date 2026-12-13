defmodule ElixirLolCode.Profiles do
  @moduledoc """
  Imperative Shell für Beschwörer-Profile.

  Orchestriert die Aufrufe an den Riot-Port (`ElixirLolCode.Ports.RiotApi.impl/0`)
  und übergibt die rohen Daten an den Functional Core
  (`ElixirLolCode.Profiles.Core`). Datenentscheidungen trifft der Core.

  Fehlerverhalten:
    * Account oder League-Einträge fehlgeschlagen → Abbruch mit `{:error, reason}`
    * Summoner fehlgeschlagen → `summoner: nil` (Core kommt damit zurecht)
    * Match-IDs fehlgeschlagen → keine Matches
    * einzelne Matches fehlgeschlagen → übersprungen (Logger.warning)
  """

  require Logger

  alias ElixirLolCode.Ports.RiotApi
  alias ElixirLolCode.Profiles.{Core, Profile}

  @match_count 20
  @match_concurrency 4
  @match_timeout 15_000
  @task_timeout 15_000

  @type reason :: :invalid_riot_id | :invalid_platform | RiotApi.error()

  @spec fetch_profile(String.t(), String.t()) :: {:ok, Profile.t()} | {:error, reason()}
  def fetch_profile(riot_id, platform) do
    api = RiotApi.impl()

    with {:ok, {game_name, tag_line}} <- Core.parse_riot_id(riot_id),
         {:ok, region} <- Core.region_for_platform(platform),
         {:ok, account} <- api.account_by_riot_id(game_name, tag_line, region),
         puuid = Map.fetch!(account, "puuid"),
         summoner_task = Task.async(fn -> api.summoner_by_puuid(puuid, platform) end),
         league_task = Task.async(fn -> api.league_entries_by_puuid(puuid, platform) end),
         ids_task = Task.async(fn -> api.match_ids_by_puuid(puuid, region, @match_count) end),
         [summoner_res, league_res, ids_res] =
           Task.await_many([summoner_task, league_task, ids_task], @task_timeout),
         {:ok, league_entries} <- league_res do
      summoner = ok_or_default(summoner_res, nil, "summoner #{puuid}")
      match_ids = ok_or_default(ids_res, [], "match ids #{puuid}")

      profile =
        Core.build_profile(%{
          platform: platform,
          account: account,
          summoner: summoner,
          league_entries: league_entries,
          raw_matches: fetch_matches(api, match_ids, region)
        })

      {:ok, profile}
    end
  end

  defp fetch_matches(api, match_ids, region) do
    match_ids
    |> Enum.take(@match_count)
    |> Task.async_stream(fn id -> {id, api.match(id, region)} end,
      max_concurrency: @match_concurrency,
      ordered: true,
      timeout: @match_timeout,
      on_timeout: :kill_task
    )
    |> Enum.flat_map(fn
      {:ok, {_id, {:ok, match}}} ->
        [match]

      {:ok, {id, {:error, reason}}} ->
        Logger.warning("Skipping match #{id}: #{inspect(reason)}")
        []

      {:exit, reason} ->
        Logger.warning("Skipping match (task exit): #{inspect(reason)}")
        []
    end)
  end

  defp ok_or_default({:ok, value}, _default, _label), do: value

  defp ok_or_default({:error, reason}, default, label) do
    Logger.warning("Failed to fetch #{label}: #{inspect(reason)}")
    default
  end
end
