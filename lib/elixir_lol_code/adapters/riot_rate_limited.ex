defmodule ElixirLolCode.Adapters.RiotRateLimited do
  @moduledoc """
  Decorator-Adapter für den Port `ElixirLolCode.Ports.RiotApi`: holt vor jedem Request
  ein Token beim app-weiten `ElixirLolCode.RateLimiter` (Schlüssel = Riot-Host, also
  Region bzw. Plattform – Riot zählt Limits pro Host) und delegiert dann an den
  inneren Adapter.

  Liefert der innere Adapter trotzdem `{:error, :rate_limited}` (429 nach seinen
  eigenen Retries), wird der Host für `penalty_ms` gesperrt.

  ## Konfiguration

      config :elixir_lol_code, :riot_api, ElixirLolCode.Adapters.RiotRateLimited
      config :elixir_lol_code, :riot_api_inner, ElixirLolCode.Adapters.RiotHttp
      config :elixir_lol_code, ElixirLolCode.Adapters.RiotRateLimited,
        penalty_ms: 10_000,               # optional
        limiter: ElixirLolCode.RateLimiter # optional
  """

  @behaviour ElixirLolCode.Ports.RiotApi

  alias ElixirLolCode.RateLimiter

  @default_penalty_ms 10_000

  @impl true
  def account_by_riot_id(game_name, tag_line, region),
    do: limited(region, :account_by_riot_id, [game_name, tag_line, region])

  @impl true
  def summoner_by_puuid(puuid, platform),
    do: limited(platform, :summoner_by_puuid, [puuid, platform])

  @impl true
  def league_entries_by_puuid(puuid, platform),
    do: limited(platform, :league_entries_by_puuid, [puuid, platform])

  @impl true
  def league_entries_by_tier(platform, tier, division, page),
    do: limited(platform, :league_entries_by_tier, [platform, tier, division, page])

  @impl true
  def match_ids_by_puuid(puuid, region, count),
    do: limited(region, :match_ids_by_puuid, [puuid, region, count])

  @impl true
  def match(match_id, region), do: limited(region, :match, [match_id, region])

  @impl true
  def match_ids_page(puuid, region, page_opts),
    do: limited(region, :match_ids_page, [puuid, region, page_opts])

  @impl true
  def timeline(match_id, region), do: limited(region, :timeline, [match_id, region])

  @impl true
  def active_game(puuid, platform), do: limited(platform, :active_game, [puuid, platform])

  @impl true
  def champion_masteries_top(puuid, platform, count),
    do: limited(platform, :champion_masteries_top, [puuid, platform, count])

  @impl true
  def champion_mastery_by_champion(puuid, platform, champion_key),
    do: limited(platform, :champion_mastery_by_champion, [puuid, platform, champion_key])

  defp limited(host, fun, args) do
    key = host |> to_string() |> String.downcase()
    limiter = Keyword.get(config(), :limiter, RateLimiter)

    :ok = RateLimiter.acquire(key, server: limiter)

    case apply(inner(), fun, args) do
      {:error, :rate_limited} = error ->
        RateLimiter.penalize(key, Keyword.get(config(), :penalty_ms, @default_penalty_ms),
          server: limiter
        )

        error

      result ->
        result
    end
  end

  defp inner, do: Application.fetch_env!(:elixir_lol_code, :riot_api_inner)

  defp config, do: Application.get_env(:elixir_lol_code, __MODULE__, [])
end
