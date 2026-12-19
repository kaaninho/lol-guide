defmodule ElixirLolCode.Adapters.ChampSelectHttp do
  @moduledoc """
  HTTP-Adapter für den Port `ElixirLolCode.Ports.ChampSelectClient` (lokale League-Client-API).

  Zugang: Der League-Client schreibt beim Start ein Lockfile in seinen Installationsordner
  (`name:pid:port:password:protocol`, z. B. `LeagueClient:1234:54321:abc:https`). Daraus
  kommen Port und Passwort; die API läuft auf `https://127.0.0.1:<port>` mit Basic-Auth
  `riot:<password>` und einem selbstsignierten Zertifikat. Die Zertifikatsprüfung ist darum –
  wie bei `LiveClientHttp` und NUR für diese lokale Adresse – abgeschaltet (`verify: :verify_none`).

  Das Lockfile wird bei jedem Aufruf frisch gelesen (Port/Passwort ändern sich mit jedem
  Client-Start) und weder gespeichert noch geloggt; Fehler enthalten nie Port oder Passwort.

  Kurzer Timeout, kein Retry (die Seiten fragen alle paar Sekunden nach).

  ## Konfiguration

      config :elixir_lol_code, #{inspect(__MODULE__)},
        lockfile_path: "C:/Riot Games/League of Legends/lockfile",
        req_options: [...]   # zuletzt gemergt, z. B. `plug: {Req.Test, ...}` im Test
  """

  @behaviour ElixirLolCode.Ports.ChampSelectClient

  @default_lockfile "C:/Riot Games/League of Legends/lockfile"
  @path "/lol-champ-select/v1/session"
  @timeout_ms 1_500
  @not_running_reasons [:econnrefused, :timeout, :closed, :nxdomain, :ehostunreach]

  @type lockfile :: %{port: pos_integer(), password: String.t(), protocol: String.t()}

  @impl true
  def session, do: session([])

  @doc "Wie `session/0`; Option `lockfile_path` überschreibt die Konfiguration (Tests)."
  @spec session(keyword()) :: {:ok, map()} | {:error, term()}
  def session(opts) do
    path =
      Keyword.get_lazy(opts, :lockfile_path, fn -> config(:lockfile_path, @default_lockfile) end)

    with {:ok, contents} <- read_lockfile(path),
         {:ok, lockfile} <- parse_lockfile(contents) do
      request(lockfile)
    end
  end

  @doc """
  Liest das Lockfile `name:pid:port:password:protocol`. Nur Port, Passwort und Protokoll
  werden behalten.
  """
  @spec parse_lockfile(String.t()) :: {:ok, lockfile()} | {:error, :invalid_lockfile}
  def parse_lockfile(contents) when is_binary(contents) do
    with [_name, _pid, port, password, protocol] <-
           contents |> String.trim() |> String.split(":", parts: 5),
         {port, ""} when port in 1..65_535 <- Integer.parse(port),
         true <- password != "" do
      {:ok, %{port: port, password: password, protocol: protocol}}
    else
      _ -> {:error, :invalid_lockfile}
    end
  end

  defp read_lockfile(path) do
    case File.read(path) do
      {:ok, contents} -> {:ok, contents}
      {:error, _reason} -> {:error, :client_not_running}
    end
  end

  defp request(%{port: port, password: password}) do
    [
      base_url: "https://127.0.0.1:#{port}",
      url: @path,
      auth: {:basic, "riot:" <> password},
      headers: [accept: "application/json"],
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

  defp map_result({:ok, %Req.Response{status: 404}}), do: {:error, :not_in_champ_select}
  defp map_result({:ok, %Req.Response{status: status}}), do: {:error, {:http_error, status}}

  defp map_result({:error, %Req.TransportError{reason: reason}})
       when reason in @not_running_reasons,
       do: {:error, :client_not_running}

  defp map_result({:error, %Req.TransportError{reason: reason}}),
    do: {:error, {:transport_error, reason}}

  # Andere Fehler können die Anfrage (mit Auth-Header) enthalten → nur den Typ weitergeben.
  defp map_result({:error, %{__struct__: struct}}), do: {:error, {:transport_error, struct}}
  defp map_result({:error, _other}), do: {:error, {:transport_error, :unknown}}

  defp config(key, default) do
    :elixir_lol_code |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
  end
end
