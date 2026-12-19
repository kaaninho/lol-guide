defmodule ElixirLolCode.Ports.ChampSelectClient do
  @moduledoc """
  Port zur Champion-Auswahl des League-Clients auf DIESEM PC (lokale League-Client-API, „LCU“).

  Nur lesend: `GET /lol-champ-select/v1/session`. Adapter geben das rohe, dekodierte JSON
  (String-Keys) zurück und kennen keine Domänenlogik. Picks/Bans werden NIE automatisiert.

  Fehler:
  - `:not_in_champ_select` – Client läuft, aber gerade keine Champion-Auswahl (404)
  - `:client_not_running` – kein Lockfile bzw. Verbindung abgelehnt/Timeout
  - `{:http_error, status}`, `{:transport_error, term}`, `:invalid_lockfile`
  """

  @type error ::
          :not_in_champ_select
          | :client_not_running
          | :invalid_lockfile
          | {:http_error, non_neg_integer()}
          | {:transport_error, term()}

  @doc "Rohes `GET /lol-champ-select/v1/session`."
  @callback session() :: {:ok, map()} | {:error, error()}

  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:elixir_lol_code, :champ_select_client)
end
