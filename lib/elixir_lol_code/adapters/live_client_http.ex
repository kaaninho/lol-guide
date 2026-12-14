defmodule ElixirLolCode.Adapters.LiveClientHttp do
  @moduledoc """
  HTTP-Adapter für den Port `ElixirLolCode.Ports.LiveClient` (Req, kein API-Key).

  Der League-Client stellt die API mit einem selbstsignierten Zertifikat auf
  `https://127.0.0.1:2999` bereit. Die Zertifikatsprüfung ist deshalb – und NUR für
  diesen Adapter mit seiner lokalen Basis-URL – abgeschaltet (`verify: :verify_none`).

  Kurzer Timeout (#{1_000} ms) und kein Retry: die Seite fragt periodisch nach, ein
  hängender Request soll sie nicht blockieren. Verbindung abgelehnt, Timeout und 404
  bedeuten „kein Spiel auf diesem PC“ → `{:error, :not_in_game}`.

  ## Konfiguration

      config :elixir_lol_code, #{inspect(__MODULE__)},
        base_url: "https://127.0.0.1:2999",
        req_options: [...]   # zuletzt gemergt, z. B. `plug: {Req.Test, ...}` im Test
  """

  @behaviour ElixirLolCode.Ports.LiveClient

  @default_base_url "https://127.0.0.1:2999"
  @timeout_ms 1_000
  @not_in_game_reasons [:econnrefused, :timeout, :closed, :nxdomain, :ehostunreach]

  @impl true
  def all_game_data do
    [
      base_url: config(:base_url, @default_base_url),
      url: "/liveclientdata/allgamedata",
      connect_options: [timeout: @timeout_ms, transport_opts: [verify: :verify_none]],
      receive_timeout: @timeout_ms,
      retry: false
    ]
    |> Keyword.merge(config(:req_options, []))
    |> Req.new()
    |> Req.request()
    |> map_result()
  end

  defp map_result({:ok, %Req.Response{status: 200, body: body}}) when is_map(body),
    do: {:ok, body}

  defp map_result({:ok, %Req.Response{status: 200}}), do: {:error, {:http_error, 200}}
  defp map_result({:ok, %Req.Response{status: 404}}), do: {:error, :not_in_game}
  defp map_result({:ok, %Req.Response{status: status}}), do: {:error, {:http_error, status}}

  defp map_result({:error, %Req.TransportError{reason: reason}})
       when reason in @not_in_game_reasons,
       do: {:error, :not_in_game}

  defp map_result({:error, %Req.TransportError{reason: reason}}),
    do: {:error, {:transport_error, reason}}

  defp map_result({:error, other}), do: {:error, {:transport_error, other}}

  defp config(key, default) do
    :elixir_lol_code |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
  end
end
