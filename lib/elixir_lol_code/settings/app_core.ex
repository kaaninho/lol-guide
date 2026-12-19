defmodule ElixirLolCode.Settings.AppCore do
  @moduledoc """
  Reine Regeln für die App-Einstellungen (Seite `/settings`): Standardwerte aus der
  Config, Validierung der Eingaben, Speicherformat (JSON) und die daraus folgende
  App-Umgebung.

  Gespeichert werden nur **Abweichungen** von der Config (`stored`, JSON-Map mit
  String-Schlüsseln). Fehlt ein Wert oder ist er ungültig, gilt die Config – sie bleibt
  Fallback. Zeiten werden in Millisekunden geführt, die Oberfläche zeigt Minuten.
  """

  alias ElixirLolCode.Settings.App

  @tiers ~w(IRON BRONZE SILVER GOLD PLATINUM EMERALD DIAMOND)
  @tier_labels %{
    "IRON" => "Eisen",
    "BRONZE" => "Bronze",
    "SILVER" => "Silber",
    "GOLD" => "Gold",
    "PLATINUM" => "Platin",
    "EMERALD" => "Smaragd",
    "DIAMOND" => "Diamant"
  }
  @auto_sync_minutes [5, 10, 15, 30, 60]
  @keep_patches 1..4
  @post_game_delay_minutes 1..5
  @background_percent 10..90
  @default_lockfile "C:/Riot Games/League of Legends/lockfile"

  @fields [
    :default_player,
    :lockfile_path,
    :pool_share,
    :tiers,
    :background_share,
    :auto_sync_interval_ms,
    :keep_patches,
    :post_game_sync,
    :post_game_delay_ms
  ]

  @type field ::
          :default_player
          | :lockfile_path
          | :pool_share
          | :tiers
          | :background_share
          | :auto_sync_interval_ms
          | :keep_patches
          | :post_game_sync
          | :post_game_delay_ms

  @typedoc "Die Config-Abschnitte, aus denen Standardwerte kommen und in die geschrieben wird."
  @type env :: %{
          dashboard: keyword(),
          champ_select: keyword(),
          meta_crawl: keyword(),
          rate_limiter: keyword(),
          auto_sync_interval_ms: term(),
          meta_retention: keyword(),
          post_game: keyword()
        }

  @doc "Alle Felder."
  @spec fields() :: [field()]
  def fields, do: @fields

  @doc "Erlaubte Ligen (Riot-Schreibweise) in Rangfolge."
  @spec tiers() :: [String.t()]
  def tiers, do: @tiers

  @doc "Deutscher Name einer Liga."
  @spec tier_label(String.t()) :: String.t()
  def tier_label(tier), do: Map.get(@tier_labels, tier, tier)

  @doc "Auswahl für das Auto-Sync-Intervall (Minuten)."
  @spec auto_sync_minutes() :: [pos_integer()]
  def auto_sync_minutes, do: @auto_sync_minutes

  @doc "Erlaubte Anzahl behaltener Patches."
  @spec keep_patches_range() :: Range.t()
  def keep_patches_range, do: @keep_patches

  @doc "Erlaubte Verzögerung nach Spielende (Minuten)."
  @spec post_game_delay_range() :: Range.t()
  def post_game_delay_range, do: @post_game_delay_minutes

  @doc "Erlaubter Hintergrundanteil des Riot-Kontingents (Prozent)."
  @spec background_range() :: Range.t()
  def background_range, do: @background_percent

  # -- Standardwerte, gespeicherte Werte ----------------------------------------

  @doc "Standardwerte aus der Config (`env`)."
  @spec defaults(env()) :: App.t()
  def defaults(env) do
    dashboard = Map.get(env, :dashboard, [])
    meta_crawl = Map.get(env, :meta_crawl, [])
    post_game = Map.get(env, :post_game, [])

    %App{
      default_player: player(dashboard[:default_player], dashboard[:default_platform]),
      lockfile_path:
        Keyword.get(Map.get(env, :champ_select, []), :lockfile_path, @default_lockfile),
      pool_share: Keyword.get(meta_crawl, :pool_share, 0.5),
      tiers: Keyword.get(meta_crawl, :tiers, ~w(SILVER GOLD)),
      background_share: Keyword.get(Map.get(env, :rate_limiter, []), :background_share, 0.8),
      auto_sync_interval_ms: interval(Map.get(env, :auto_sync_interval_ms)),
      keep_patches: Keyword.get(Map.get(env, :meta_retention, []), :keep_patches, 2),
      post_game_sync: Keyword.get(post_game, :enabled, true),
      post_game_delay_ms: Keyword.get(post_game, :sync_delay_ms, :timer.minutes(2))
    }
  end

  @doc "Wirksame Werte: gespeicherte Abweichungen über den Standardwerten (ungültige ignoriert)."
  @spec effective(App.t(), map() | nil) :: App.t()
  def effective(%App{} = defaults, stored) do
    Enum.reduce(overrides(stored), defaults, fn {field, value}, app ->
      Map.put(app, field, value)
    end)
  end

  @doc "Gültige gespeicherte Abweichungen als `%{field => value}`."
  @spec overrides(map() | nil) :: %{field() => term()}
  def overrides(stored) when is_map(stored) do
    for field <- @fields,
        {:ok, raw} <- [Map.fetch(stored, Atom.to_string(field))],
        {:ok, value} <- [cast(field, raw)],
        into: %{},
        do: {field, value}
  end

  def overrides(_stored), do: %{}

  @doc "Wert speichern (in die JSON-Map der Abweichungen)."
  @spec put(map() | nil, field(), term()) :: map()
  def put(stored, field, value) when field in @fields do
    Map.put(stored || %{}, Atom.to_string(field), dump(field, value))
  end

  @doc "Abweichung entfernen → wieder Config-Standard."
  @spec reset(map() | nil, field()) :: map()
  def reset(stored, field) when field in @fields,
    do: Map.delete(stored || %{}, Atom.to_string(field))

  # -- Eingaben aus dem Formular ----------------------------------------------

  @doc """
  Eingabe (Formularwert) prüfen und in den internen Wert übersetzen.
  `{:ok, :reset}` bedeutet „zurück auf den Config-Standard“ (leere Eingabe).
  """
  @spec parse(field() | String.t(), term()) :: {:ok, term()} | {:error, String.t()}
  def parse(field, input) when is_binary(field) do
    case Enum.find(@fields, &(Atom.to_string(&1) == field)) do
      nil -> {:error, "Unbekannte Einstellung."}
      field -> parse(field, input)
    end
  end

  def parse(:default_player, input) do
    case trim(input) do
      "" ->
        {:ok, :reset}

      value ->
        with [platform, riot_id] <- String.split(value, "|", parts: 2),
             [name, tag] when name != "" and tag != "" <- String.split(riot_id, "#", parts: 2),
             true <- platform =~ ~r/^[a-z0-9]+$/ do
          {:ok, %{riot_id: riot_id, platform: platform}}
        else
          _ -> {:error, "Bitte einen Spieler aus der Liste wählen."}
        end
    end
  end

  def parse(:lockfile_path, input) do
    case trim(input) do
      "" -> {:ok, :reset}
      path -> {:ok, lockfile_path(path)}
    end
  end

  def parse(:pool_share, input) do
    with {:ok, percent} <- integer_in(input, 0..100, "Anteil zwischen 0 und 100 %."),
         do: {:ok, percent / 100}
  end

  def parse(:background_share, input) do
    range = @background_percent

    with {:ok, percent} <-
           integer_in(input, range, "Anteil zwischen #{range.first} und #{range.last} %."),
         do: {:ok, percent / 100}
  end

  def parse(:tiers, input) when is_list(input) do
    case Enum.filter(
           @tiers,
           &(&1 in Enum.map(input, fn t -> t |> to_string() |> String.upcase() end))
         ) do
      [] -> {:error, "Mindestens eine Liga wählen."}
      tiers -> {:ok, tiers}
    end
  end

  def parse(:tiers, _input), do: {:error, "Mindestens eine Liga wählen."}

  def parse(:auto_sync_interval_ms, input) do
    case to_integer(input) do
      {:ok, minutes} when minutes in @auto_sync_minutes -> {:ok, :timer.minutes(minutes)}
      _ -> {:error, "Intervall: #{Enum.join(@auto_sync_minutes, "/")} Minuten."}
    end
  end

  def parse(:keep_patches, input) do
    range = @keep_patches
    integer_in(input, range, "Zwischen #{range.first} und #{range.last} Patches.")
  end

  def parse(:post_game_sync, input) do
    case input do
      value when value in [true, "true", "on"] -> {:ok, true}
      value when value in [false, "false", "off", nil, ""] -> {:ok, false}
      _ -> {:error, "Ungültiger Wert."}
    end
  end

  def parse(:post_game_delay_ms, input) do
    range = @post_game_delay_minutes

    with {:ok, minutes} <-
           integer_in(input, range, "Zwischen #{range.first} und #{range.last} Minuten."),
         do: {:ok, :timer.minutes(minutes)}
  end

  @doc """
  Pfad zur Lockfile aus einer Eingabe: Backslashes → `/`, ohne abschließenden `/`;
  ein Ordner (Name endet nicht auf `lockfile`) bekommt `/lockfile` angehängt.
  """
  @spec lockfile_path(String.t()) :: String.t()
  def lockfile_path(input) do
    path = input |> String.trim() |> String.replace("\\", "/") |> String.trim_trailing("/")

    if path |> Path.basename() |> String.downcase() == "lockfile",
      do: path,
      else: path <> "/lockfile"
  end

  @doc """
  Port aus dem Inhalt der League-Client-Lockfile (`Name:PID:Port:Passwort:Protokoll`).
  Das Passwort wird bewusst nicht zurückgegeben.
  """
  @spec lockfile_port(String.t()) :: {:ok, pos_integer()} | {:error, :invalid_lockfile}
  def lockfile_port(contents) when is_binary(contents) do
    with [_name, _pid, port, _password, _protocol] <-
           contents |> String.trim() |> String.split(":"),
         {port, ""} when port > 0 and port < 65_536 <- Integer.parse(port) do
      {:ok, port}
    else
      _ -> {:error, :invalid_lockfile}
    end
  end

  # -- Umgebung ---------------------------------------------------------------

  @doc """
  Neue Config-Abschnitte aus den wirksamen Werten: die bisherigen (`env`) mit den Werten
  überschrieben. Ein abgeschalteter Auto-Sync (`nil`) bleibt abgeschaltet.
  """
  @spec env(env(), App.t()) :: env()
  def env(env, %App{} = app) do
    dashboard =
      case app.default_player do
        %{riot_id: riot_id, platform: platform} ->
          Keyword.merge(env.dashboard, default_player: riot_id, default_platform: platform)

        nil ->
          env.dashboard
      end

    %{
      dashboard: dashboard,
      champ_select: Keyword.put(env.champ_select, :lockfile_path, app.lockfile_path),
      meta_crawl: Keyword.merge(env.meta_crawl, tiers: app.tiers, pool_share: app.pool_share),
      rate_limiter: Keyword.put(env.rate_limiter, :background_share, app.background_share),
      auto_sync_interval_ms: app.auto_sync_interval_ms,
      meta_retention: Keyword.put(env.meta_retention, :keep_patches, app.keep_patches),
      post_game:
        Keyword.merge(env.post_game,
          enabled: app.post_game_sync,
          sync_delay_ms: app.post_game_delay_ms
        )
    }
  end

  # -- intern -----------------------------------------------------------------

  # Gespeicherte JSON-Werte zurück in interne Werte (gleiche Regeln wie die Eingabe).
  defp cast(:default_player, %{"riot_id" => riot_id, "platform" => platform})
       when is_binary(riot_id) and is_binary(platform),
       do: parse(:default_player, "#{platform}|#{riot_id}")

  defp cast(:default_player, _raw), do: :error

  defp cast(:lockfile_path, raw) when is_binary(raw) and raw != "",
    do: {:ok, lockfile_path(raw)}

  defp cast(field, raw) when field in [:pool_share, :background_share] and is_number(raw),
    do: parse(field, round(raw * 100))

  defp cast(field, raw)
       when field in [:auto_sync_interval_ms, :post_game_delay_ms] and is_integer(raw),
       do: parse(field, div(raw, 60_000))

  defp cast(:tiers, raw) when is_list(raw), do: parse(:tiers, raw)
  defp cast(:keep_patches, raw) when is_integer(raw), do: parse(:keep_patches, raw)
  defp cast(:post_game_sync, raw) when is_boolean(raw), do: {:ok, raw}
  defp cast(_field, _raw), do: :error

  defp dump(:default_player, %{riot_id: riot_id, platform: platform}),
    do: %{"riot_id" => riot_id, "platform" => platform}

  defp dump(_field, value), do: value

  defp player(riot_id, platform) when is_binary(riot_id) and riot_id != "",
    do: %{riot_id: riot_id, platform: platform}

  defp player(_riot_id, _platform), do: nil

  defp interval(ms) when is_integer(ms) and ms > 0, do: ms
  defp interval(_disabled), do: nil

  defp integer_in(input, range, message) do
    case to_integer(input) do
      {:ok, value} -> if value in range, do: {:ok, value}, else: {:error, message}
      :error -> {:error, message}
    end
  end

  defp to_integer(value) when is_integer(value), do: {:ok, value}

  defp to_integer(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {int, ""} -> {:ok, int}
      _ -> :error
    end
  end

  defp to_integer(_value), do: :error

  defp trim(value) when is_binary(value), do: String.trim(value)
  defp trim(_value), do: ""
end
