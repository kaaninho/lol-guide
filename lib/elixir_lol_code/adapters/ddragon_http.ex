defmodule ElixirLolCode.Adapters.DDragonHttp do
  @moduledoc """
  HTTP-Adapter für den Port `ElixirLolCode.Ports.GameData` (Data Dragon, ohne API-Key).

  Übersetzt nur zwischen HTTP und JSON. Zusätzliche Req-Optionen über
  `config :elixir_lol_code, #{inspect(__MODULE__)}, req_options: [...]`.
  """

  @behaviour ElixirLolCode.Ports.GameData

  @base_url "https://ddragon.leagueoflegends.com"

  @impl true
  def champions(version), do: fetch(version, "champion.json", &is_map/1)

  @impl true
  def items(version), do: fetch(version, "item.json", &is_map/1)

  @impl true
  def runes(version), do: fetch(version, "runesReforged.json", &is_list/1)

  @impl true
  def summoner_spells(version), do: fetch(version, "summoner.json", &is_map/1)

  defp fetch(version, file, valid_body?) do
    [
      base_url: @base_url,
      url: "/cdn/#{URI.encode(version, &URI.char_unreserved?/1)}/data/de_DE/#{file}",
      receive_timeout: 5_000,
      max_retries: 1
    ]
    |> Keyword.merge(configured_req_options())
    |> Req.new()
    |> Req.request()
    |> map_result(valid_body?)
  end

  defp map_result({:ok, %Req.Response{status: 200, body: body}} = result, valid_body?) do
    if valid_body?.(body), do: {:ok, body}, else: map_result(result)
  end

  defp map_result(result, _valid_body?), do: map_result(result)

  defp map_result({:ok, %Req.Response{status: 404}}), do: {:error, :not_found}
  defp map_result({:ok, %Req.Response{status: status}}), do: {:error, {:http_error, status}}

  defp map_result({:error, %Req.TransportError{reason: reason}}),
    do: {:error, {:transport_error, reason}}

  defp map_result({:error, other}), do: {:error, {:transport_error, other}}

  defp configured_req_options do
    :elixir_lol_code |> Application.get_env(__MODULE__, []) |> Keyword.get(:req_options, [])
  end
end
