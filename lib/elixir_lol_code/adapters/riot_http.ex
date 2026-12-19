defmodule ElixirLolCode.Adapters.RiotHttp do
  @moduledoc """
  HTTP-Adapter für den Port `ElixirLolCode.Ports.RiotApi` auf Basis von `Req`.

  Übersetzt nur zwischen HTTP und dekodierten JSON-Maps und mappt Fehler auf die
  Port-Konvention. Keine Geschäftslogik.

  ## Konfiguration

    * `config :elixir_lol_code, :riot_api_key, "..."` – API-Key (Header `X-Riot-Token`).
      Fehlt er (oder ist leer), wird ohne Request `{:error, :unauthorized}` geliefert.
    * `config :elixir_lol_code, #{inspect(__MODULE__)}, req_options: [...]` – zusätzliche
      Req-Optionen, die zuletzt gemergt werden (z. B. in Tests
      `plug: {Req.Test, #{inspect(__MODULE__)}}, retry: false`).

  ## Retries

  GET-Requests werden bei 429/5xx (und transienten Transportfehlern) höchstens
  2-mal wiederholt. Ein `Retry-After`-Header wird respektiert, die Wartezeit
  pro Versuch aber auf 5 s begrenzt. Über `req_options` (`retry: false`,
  `max_retries: n`) übersteuerbar.
  """

  @behaviour ElixirLolCode.Ports.RiotApi

  require Logger

  @max_retries 2
  @max_retry_delay_ms 5_000
  @retry_statuses [408, 429, 500, 502, 503, 504]
  @retry_transport_reasons [:timeout, :econnrefused, :closed]

  @impl true
  def account_by_riot_id(game_name, tag_line, region) do
    get(region, ["riot", "account", "v1", "accounts", "by-riot-id", game_name, tag_line])
  end

  @impl true
  def summoner_by_puuid(puuid, platform) do
    get(platform, ["lol", "summoner", "v4", "summoners", "by-puuid", puuid])
  end

  @impl true
  def league_entries_by_puuid(puuid, platform) do
    get(platform, ["lol", "league", "v4", "entries", "by-puuid", puuid])
  end

  @impl true
  def league_entries_by_tier(platform, tier, division, page) do
    get(platform, ["lol", "league", "v4", "entries", "RANKED_SOLO_5x5", tier, division],
      params: [page: page]
    )
  end

  @impl true
  def match_ids_by_puuid(puuid, region, count) do
    get(region, ["lol", "match", "v5", "matches", "by-puuid", puuid, "ids"],
      params: [start: 0, count: count]
    )
  end

  @impl true
  def match(match_id, region) do
    get(region, ["lol", "match", "v5", "matches", match_id])
  end

  @impl true
  def match_ids_page(puuid, region, page_opts) do
    params =
      [
        start: Map.get(page_opts, :start, 0),
        count: Map.get(page_opts, :count),
        queue: Map.get(page_opts, :queue),
        startTime: Map.get(page_opts, :start_time)
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    get(region, ["lol", "match", "v5", "matches", "by-puuid", puuid, "ids"], params: params)
  end

  @impl true
  def timeline(match_id, region) do
    get(region, ["lol", "match", "v5", "matches", match_id, "timeline"])
  end

  @impl true
  def active_game(puuid, platform) do
    get(platform, ["lol", "spectator", "v5", "active-games", "by-summoner", puuid])
  end

  @impl true
  def champion_masteries_top(puuid, platform, count) do
    get(
      platform,
      ["lol", "champion-mastery", "v4", "champion-masteries", "by-puuid", puuid, "top"],
      params: [count: count]
    )
  end

  @impl true
  def champion_mastery_by_champion(puuid, platform, champion_key) do
    get(platform, [
      "lol",
      "champion-mastery",
      "v4",
      "champion-masteries",
      "by-puuid",
      puuid,
      "by-champion",
      champion_key
    ])
  end

  # -- HTTP ------------------------------------------------------------------

  defp get(host, segments, extra \\ []) do
    case api_key() do
      nil -> {:error, :unauthorized}
      key -> do_get(host, segments, key, extra)
    end
  end

  defp do_get(host, segments, key, extra) do
    options =
      [
        method: :get,
        base_url: "https://#{encode_segment(host)}.api.riotgames.com",
        url: build_path(segments),
        headers: [{"x-riot-token", key}],
        retry: &retry?/2,
        max_retries: @max_retries,
        # Wiederholungen sind Routine (Rate-Limit) → Kategorie „Riot-API“ statt Warnung.
        retry_log_level: :info
      ]
      |> Keyword.merge(extra)
      |> Keyword.merge(configured_req_options())

    started = System.monotonic_time(:millisecond)
    result = options |> Req.new() |> Req.request()
    log_request(host, options[:url], result, System.monotonic_time(:millisecond) - started)
    map_result(result)
  rescue
    exception -> {:error, {:transport_error, exception}}
  end

  # Debug-Zeile je Anfrage (Einstellungsseite: „Riot-API & Rate-Limiter“); nie mit API-Key.
  defp log_request(host, path, result, ms) do
    Logger.debug(fn ->
      outcome =
        case result do
          {:ok, %Req.Response{status: status}} -> "#{status}"
          {:error, exception} -> "Fehler #{inspect(exception.__struct__)}"
        end

      "Riot GET #{host} #{path} → #{outcome} (#{ms} ms)"
    end)
  end

  defp map_result({:ok, %Req.Response{status: 200, body: body}}), do: {:ok, body}
  defp map_result({:ok, %Req.Response{status: 401}}), do: {:error, :unauthorized}
  defp map_result({:ok, %Req.Response{status: 403}}), do: {:error, :forbidden}
  defp map_result({:ok, %Req.Response{status: 404}}), do: {:error, :not_found}
  defp map_result({:ok, %Req.Response{status: 429}}), do: {:error, :rate_limited}
  defp map_result({:ok, %Req.Response{status: status}}), do: {:error, {:http_error, status}}

  defp map_result({:error, %Req.TransportError{reason: reason}}),
    do: {:error, {:transport_error, reason}}

  defp map_result({:error, exception}), do: {:error, {:transport_error, exception}}

  # Req-Retry-Funktion: liefert `{:delay, ms}` (Retry-After respektiert, gedeckelt) oder `false`.
  defp retry?(request, %Req.Response{status: status} = response)
       when status in @retry_statuses do
    delay = Req.Response.get_retry_after(response) || backoff(request)
    {:delay, min(delay, @max_retry_delay_ms)}
  end

  defp retry?(request, %Req.TransportError{reason: reason})
       when reason in @retry_transport_reasons do
    {:delay, min(backoff(request), @max_retry_delay_ms)}
  end

  defp retry?(_request, _response_or_exception), do: false

  defp backoff(request) do
    attempt = Req.Request.get_private(request, :req_retry_count, 0)
    Integer.pow(2, attempt) * 500
  end

  defp build_path(segments) do
    "/" <> Enum.map_join(segments, "/", &encode_segment/1)
  end

  defp encode_segment(segment), do: URI.encode(to_string(segment), &URI.char_unreserved?/1)

  defp api_key do
    case Application.get_env(:elixir_lol_code, :riot_api_key) do
      key when is_binary(key) and key != "" -> key
      _ -> nil
    end
  end

  defp configured_req_options do
    :elixir_lol_code
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:req_options, [])
  end
end
