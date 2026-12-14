defmodule ElixirLolCode.Ports.LiveClient do
  @moduledoc """
  Port zur Live Client Data API des League-Clients (`https://127.0.0.1:2999/liveclientdata`).

  Die API läuft nur während eines Spiels auf DEM Rechner, auf dem gespielt wird, und
  liefert Daten aus Sicht dieses Spielers (`activePlayer`). Adapter geben das rohe,
  dekodierte JSON von `allgamedata` (String-Keys) zurück und kennen keine Domänenlogik.

  Fehler: `:not_in_game`, wenn kein Spiel läuft (Verbindung abgelehnt, Timeout, 404),
  sonst `{:http_error, status}` oder `{:transport_error, term}`.
  """

  @type error :: :not_in_game | {:http_error, non_neg_integer()} | {:transport_error, term()}

  @doc "Rohes `GET /liveclientdata/allgamedata`."
  @callback all_game_data() :: {:ok, map()} | {:error, error()}

  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :live_client)
end
