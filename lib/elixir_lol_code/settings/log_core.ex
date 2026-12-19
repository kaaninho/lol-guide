defmodule ElixirLolCode.Settings.LogCore do
  @moduledoc """
  Reine Regeln für die Terminal-Ausgaben des Servers (Einstellungsseite „Server-Ausgaben“).

  Jedes Log-Ereignis wird anhand seiner Metadaten (`:mfa`, sonst `:domain`) genau einer
  Kategorie zugeordnet (`category/1`). Ob es ausgegeben wird, entscheidet `keep?/3`:
  Warnungen und Fehler (`:warning` und schwerer) immer, alles darunter nur, wenn die
  Kategorie eingeschaltet ist.

  Zuordnung (erste passende Regel gewinnt, verglichen werden ganze Modul-Segmente,
  `ElixirLolCode.Meta` passt also auf `ElixirLolCode.Meta.Ingest`, aber nicht auf
  `ElixirLolCode.MetaBoard`):

    * `:sql` – `Ecto.*`, `DBConnection.*`, `Exqlite.*`
    * `:http` – `Phoenix.Logger`, `Phoenix.LiveReloader*`, `Phoenix.CodeReloader*`,
      `Phoenix.Endpoint*`, `Plug.*`, `Bandit.*`, `ThousandIsland.*`
    * `:live_view` – `Phoenix.LiveView.*`
    * `:riot` – `ElixirLolCode.Adapters.RiotHttp`, `…RiotRateLimited`,
      `ElixirLolCode.RateLimiter`, `ElixirLolCode.RateLimit.*`, `Req.*`, `Finch.*`, `Mint.*`
    * `:background` – `ElixirLolCode.Sync*`, `ElixirLolCode.MetaCrawl*`,
      `ElixirLolCode.Meta` (+ Untermodule), `ElixirLolCode.MetaRetention*`
    * `:other` – alles andere (auch Ereignisse ohne `:mfa`, z. B. OTP-Berichte)
  """

  @type category :: :sql | :http | :live_view | :riot | :background | :other
  @type enabled :: %{category() => boolean()}
  @type info :: %{key: category(), label: String.t(), description: String.t()}

  @categories [
    %{
      key: :sql,
      label: "Datenbank-Abfragen (SQL)",
      description: "Jede Ecto-/SQLite-Abfrage („QUERY OK …“) – der Meta-Crawler schreibt ständig."
    },
    %{
      key: :http,
      label: "Web-Anfragen (HTTP)",
      description: "Seitenaufrufe und Antworten des Servers („GET /… Sent 200“), Live-Reload."
    },
    %{
      key: :live_view,
      label: "LiveView-Ereignisse",
      description: "MOUNT, HANDLE EVENT, HANDLE PARAMS, „Replied in …“."
    },
    %{
      key: :riot,
      label: "Riot-API & Rate-Limiter",
      description:
        "Jede Anfrage an die Riot-API mit Status und Dauer sowie Wiederholungen ausgehender HTTP-Anfragen (Req)."
    },
    %{
      key: :background,
      label: "Sync & Meta-Crawler",
      description:
        "Info-/Debug-Meldungen der Hintergrundprozesse: Sync, Auto-Sync, Meta-Crawler, Meta-Bereinigung."
    },
    %{
      key: :other,
      label: "Sonstige Debug-/Info-Meldungen",
      description: "Alles, was keiner anderen Kategorie zugeordnet ist (z. B. OTP-Berichte)."
    }
  ]

  @keys Enum.map(@categories, & &1.key)

  # Regeln: {Kategorie, Modul-Präfixe als Segmentlisten}; Reihenfolge = Priorität.
  @rules [
    {:sql, [~w(Ecto), ~w(DBConnection), ~w(Exqlite)]},
    {:http,
     [
       ~w(Phoenix Logger),
       ~w(Phoenix LiveReloader),
       ~w(Phoenix CodeReloader),
       ~w(Phoenix Endpoint),
       ~w(Plug),
       ~w(Bandit),
       ~w(ThousandIsland)
     ]},
    {:live_view, [~w(Phoenix LiveView)]},
    {:riot,
     [
       ~w(ElixirLolCode Adapters RiotHttp),
       ~w(ElixirLolCode Adapters RiotRateLimited),
       ~w(ElixirLolCode RateLimiter),
       ~w(ElixirLolCode RateLimit),
       ~w(Req),
       ~w(Finch),
       ~w(Mint)
     ]},
    {:background,
     [
       ~w(ElixirLolCode Sync),
       ~w(ElixirLolCode MetaCrawl),
       ~w(ElixirLolCode Meta),
       ~w(ElixirLolCode MetaRetention)
     ]}
  ]

  # Schwere je Level (Erlang `:logger`); `:warning` und schwerer gehen immer durch.
  @severity %{
    emergency: 0,
    alert: 1,
    critical: 2,
    error: 3,
    warning: 4,
    notice: 5,
    info: 6,
    debug: 7
  }

  @doc "Alle Kategorien mit Beschriftung, in Anzeigereihenfolge."
  @spec categories() :: [info()]
  def categories, do: @categories

  @doc "Die Kategorie-Schlüssel in Anzeigereihenfolge."
  @spec keys() :: [category()]
  def keys, do: @keys

  @doc "Standard: alle Kategorien aus (nur Warnungen und Fehler)."
  @spec defaults() :: enabled()
  def defaults, do: all(false)

  @doc "Alle Kategorien auf denselben Wert."
  @spec all(boolean()) :: enabled()
  def all(on?) when is_boolean(on?), do: Map.new(@keys, &{&1, on?})

  @doc "Eine Kategorie umschalten; unbekannte Schlüssel → `{:error, :unknown_category}`."
  @spec put(enabled(), category() | String.t(), boolean()) ::
          {:ok, enabled()} | {:error, :unknown_category}
  def put(enabled, key, on?) when is_boolean(on?) do
    case to_key(key) do
      nil -> {:error, :unknown_category}
      key -> {:ok, Map.put(enabled, key, on?)}
    end
  end

  @doc """
  Gespeicherten Wert (JSON-Map mit String-Schlüsseln, oder `nil`) in den Zustand übersetzen.
  Fehlende oder ungültige Einträge bekommen den Standard, unbekannte werden ignoriert.
  """
  @spec from_stored(map() | nil) :: enabled()
  def from_stored(stored) when is_map(stored) do
    Map.new(@keys, fn key ->
      value = Map.get(stored, Atom.to_string(key), Map.get(stored, key))
      {key, if(is_boolean(value), do: value, else: Map.fetch!(defaults(), key))}
    end)
  end

  def from_stored(_), do: defaults()

  @doc "Zustand als JSON-taugliche Map (String-Schlüssel) zum Speichern."
  @spec to_stored(enabled()) :: %{String.t() => boolean()}
  def to_stored(enabled) do
    enabled |> from_stored() |> Map.new(fn {key, on?} -> {Atom.to_string(key), on?} end)
  end

  @doc "Kategorie eines Log-Ereignisses anhand seiner Metadaten."
  @spec category(map()) :: category()
  def category(meta) when is_map(meta) do
    segments = meta |> module() |> segments()

    Enum.find_value(@rules, :other, fn {category, prefixes} ->
      if Enum.any?(prefixes, &List.starts_with?(segments, &1)), do: category
    end)
  end

  @doc """
  Soll ein Ereignis mit `level` und `meta` ausgegeben werden?
  `:warning` und schwerer immer; sonst nur, wenn seine Kategorie eingeschaltet ist.
  """
  @spec keep?(atom(), map(), enabled()) :: boolean()
  def keep?(level, meta, enabled) do
    severe?(level) or Map.get(enabled, category(meta), false)
  end

  @doc "`:warning` oder schwerer?"
  @spec severe?(atom()) :: boolean()
  def severe?(level), do: Map.get(@severity, level, 0) <= @severity.warning

  defp module(%{mfa: {module, _fun, _arity}}) when is_atom(module), do: module
  defp module(_meta), do: nil

  defp segments(nil), do: []

  defp segments(module) do
    case Atom.to_string(module) do
      "Elixir." <> name -> String.split(name, ".")
      _erlang_module -> []
    end
  end

  defp to_key(key) when key in @keys, do: key

  defp to_key(key) when is_binary(key),
    do: Enum.find(@keys, &(Atom.to_string(&1) == key))

  defp to_key(_key), do: nil
end
