defmodule ElixirLolCode.MetaCrawl.Runner.Core do
  @moduledoc """
  Functional Core des Meta-Crawler-Runners (rein: keine Zeit, kein IO, keine Prozesse).

  Entscheidet, was ein Arbeitsschritt tut (`plan?/2`), was nach einem Schritt passiert
  (`after_step/3`: neuer Zustand, Wartezeit, Fehlertext), wie ein Ingest-Ergebnis zum
  Job-Status wird (`job_status/1`) und baut den `MetaCrawl.Status` zusammen.

  Zeiten sind Millisekunden (`now_ms`, Unix-Zeit), damit sich die Stunde zählen lässt.
  """

  alias ElixirLolCode.MetaCrawl.Status

  @hour_ms 3_600_000

  @default_opts %{
    low_water: 20,
    idle_ms: 30_000,
    error_ms: 30_000,
    max_error_ms: 600_000,
    rate_limited_ms: 120_000,
    broadcast_ms: 2_000
  }

  @typedoc """
  Ergebnis eines Arbeitsschritts (aus `MetaCrawl.Runner`):

  - `{:processed, :done | :skipped | :failed}` – ein Spiel abgearbeitet
  - `:idle` – keine Arbeit in der Warteschlange
  - `:rate_limited` – Riot hat 429 geliefert (Spiel bleibt offen)
  - `{:error, reason}` – Fehler ohne abgearbeitetes Spiel (Planner, Absturz …)
  """
  @type outcome ::
          {:processed, :done | :skipped | :failed}
          | :idle
          | :rate_limited
          | {:error, term()}

  @typedoc "Was der Runner über sich weiß (ohne Zähler aus den Stores)."
  @type info :: %{
          state: Status.state(),
          last_error: String.t() | nil,
          done_at: [integer()],
          consecutive_errors: non_neg_integer(),
          updated_at: DateTime.t() | nil
        }

  @doc "Standard-Optionen (Wartezeiten in ms, Mindestlänge der Warteschlange)."
  @spec default_opts() :: map()
  def default_opts, do: @default_opts

  @doc "Optionen mit Defaults zusammenführen (unbekannte Schlüssel werden ignoriert)."
  @spec opts(keyword() | map()) :: map()
  def opts(overrides) do
    overrides = Map.new(overrides)
    Map.merge(@default_opts, Map.take(overrides, Map.keys(@default_opts)))
  end

  @doc "Anfangszustand; `paused` kommt aus dem gespeicherten Zustand (`\"runner\"`)."
  @spec initial_info(map() | nil, DateTime.t()) :: info()
  def initial_info(saved, now) do
    %{
      state: if(paused?(saved), do: :paused, else: :waiting),
      last_error: nil,
      done_at: [],
      consecutive_errors: 0,
      updated_at: now
    }
  end

  @doc "Ob ein gespeicherter Runner-Zustand „pausiert“ bedeutet."
  @spec paused?(map() | nil) :: boolean()
  def paused?(%{"paused" => true}), do: true
  def paused?(_saved), do: false

  @doc "Gespeicherter Runner-Zustand für `CrawlStore.put_state(\"runner\", …)`."
  @spec saved_state(boolean()) :: map()
  def saved_state(paused) when is_boolean(paused), do: %{"paused" => paused}

  @doc "Soll vor dem nächsten Spiel der Planner die Warteschlange auffüllen?"
  @spec plan?(non_neg_integer(), map()) :: boolean()
  def plan?(pending, opts), do: pending < opts.low_water

  @doc """
  Endstatus eines Jobs aus dem Ergebnis von `Meta.Ingest.ingest/3`:
  `:ok` → `:done`, `:duplicate`/`{:skipped, _}` → `:skipped`, `{:error, :no_item_data}` →
  `:keep` (Item-Katalog gerade nicht ladbar: liegt nicht am Spiel, Job bleibt offen ohne
  Fehlversuch), sonstige `{:error, _}` → `:failed`.
  """
  @spec job_status(:ok | :duplicate | {:skipped, term()} | {:error, term()}) ::
          :done | :skipped | :failed | :keep
  def job_status(:ok), do: :done
  def job_status(:duplicate), do: :skipped
  def job_status({:skipped, _reason}), do: :skipped
  def job_status({:error, :no_item_data}), do: :keep
  def job_status({:error, _reason}), do: :failed

  @doc """
  Was ein Riot-Fehler beim Laden eines Spiels für den Job bedeutet:
  `:not_found` → `:skip` (gelöscht), `:rate_limited` → `:retry` (bleibt offen, kein
  Fehlversuch), `:unauthorized`/`:forbidden`/Netzwerkfehler → `:keep` (liegt nicht am
  Spiel, z. B. abgelaufener API-Key: bleibt offen, kein Fehlversuch – sonst liefe die ganze
  Warteschlange auf `:failed`), alles andere → `:fail` (Fehlversuch, nach 3 endgültig).
  """
  @spec fetch_error(term()) :: :skip | :retry | :keep | :fail
  def fetch_error(:not_found), do: :skip
  def fetch_error(:rate_limited), do: :retry
  def fetch_error(reason) when reason in [:unauthorized, :forbidden], do: :keep
  def fetch_error({:transport_error, _reason}), do: :keep
  def fetch_error(_reason), do: :fail

  @doc """
  Zustand nach einem Arbeitsschritt. Liefert `{info, wait_ms}`; `wait_ms` ist die Pause
  bis zum nächsten Schritt (0 = sofort weiter, der Rate-Limiter bremst selbst).

  - Spiel abgearbeitet: `:running`, sofort weiter; `:done` zählt für die letzte Stunde.
  - Keine Arbeit: `:waiting`, `idle_ms`.
  - 429: `:waiting`, `rate_limited_ms`.
  - Fehler: `:error` mit Text, `error_ms` verdoppelt je Fehler in Folge (bis `max_error_ms`).
  - Ein abgearbeitetes Spiel nach Fehlern setzt den Fehlerzähler zurück; ein fehlgeschlagenes
    Spiel (`:failed`) zählt als Fehler (der Store zählt die Versuche je Spiel).
  """
  @spec after_step(info(), outcome(), %{now_ms: integer(), now: DateTime.t(), opts: map()}) ::
          {info(), non_neg_integer()}
  def after_step(info, outcome, %{now_ms: now_ms, now: now, opts: opts}) do
    info = %{info | done_at: prune(info.done_at, now_ms), updated_at: now}

    case outcome do
      {:processed, :done} ->
        {%{ok(info) | done_at: [now_ms | info.done_at]}, 0}

      {:processed, :skipped} ->
        {ok(info), 0}

      {:processed, :failed} ->
        error(info, "Spiel konnte nicht ausgewertet werden", opts)

      :idle ->
        {%{info | state: :waiting, consecutive_errors: 0}, opts.idle_ms}

      :rate_limited ->
        {%{info | state: :waiting}, opts.rate_limited_ms}

      {:error, reason} ->
        error(info, format_error(reason), opts)
    end
  end

  defp ok(info), do: %{info | state: :running, consecutive_errors: 0, last_error: nil}

  defp error(info, message, opts) do
    errors = info.consecutive_errors + 1
    info = %{info | state: :error, last_error: message, consecutive_errors: errors}
    {info, backoff_ms(errors, opts)}
  end

  @doc "Wartezeit nach `errors` Fehlern in Folge: `error_ms · 2^(errors-1)`, höchstens `max_error_ms`."
  @spec backoff_ms(pos_integer(), map()) :: non_neg_integer()
  def backoff_ms(errors, opts) when errors >= 1 do
    min(opts.error_ms * Integer.pow(2, min(errors - 1, 20)), opts.max_error_ms)
  end

  @doc "Zeitstempel (ms) der letzten Stunde behalten."
  @spec prune([integer()], integer()) :: [integer()]
  def prune(timestamps, now_ms), do: Enum.filter(timestamps, &(&1 > now_ms - @hour_ms))

  @doc "Wie viele Zeitstempel in der letzten Stunde liegen."
  @spec count_last_hour([integer()], integer()) :: non_neg_integer()
  def count_last_hour(timestamps, now_ms), do: timestamps |> prune(now_ms) |> length()

  @doc """
  Sofort melden bei Zustandswechsel, sonst höchstens alle `broadcast_ms`
  (`last_ms` = Zeitpunkt der letzten Meldung, `nil` = noch nie).
  """
  @spec broadcast?(Status.state(), Status.state(), integer() | nil, integer(), map()) ::
          boolean()
  def broadcast?(old_state, new_state, last_ms, now_ms, opts) do
    old_state != new_state or is_nil(last_ms) or now_ms - last_ms >= opts.broadcast_ms
  end

  @doc """
  Status für Oberfläche/PubSub aus Runner-Wissen und Zählern der Stores. `done_last_hour`
  (aus dem `CrawlStore`, überlebt Neustarts) hat Vorrang vor den Zeitstempeln des Runners.
  """
  @spec status(info() | nil, map(), list(), integer(), non_neg_integer() | nil) :: Status.t()
  def status(info, counts, patches, now_ms, done_last_hour \\ nil)

  def status(nil, counts, patches, _now_ms, done_last_hour) do
    %Status{
      state: :disabled,
      counts: counts,
      patches: patches,
      matches_last_hour: done_last_hour || 0
    }
  end

  def status(info, counts, patches, now_ms, done_last_hour) do
    %Status{
      state: info.state,
      counts: counts,
      matches_last_hour: done_last_hour || count_last_hour(info.done_at, now_ms),
      patches: patches,
      last_error: info.last_error,
      updated_at: info.updated_at
    }
  end

  @doc """
  Teilnehmer eines Roh-Matches (match-v5) für `MetaCrawl.Planner.feedback/3`:
  `%{puuid, role (teamPosition, leer → nil), champion (championName)}`.
  """
  @spec participants(map()) :: [
          %{puuid: String.t(), role: String.t() | nil, champion: String.t()}
        ]
  def participants(%{"info" => %{"participants" => participants}}) when is_list(participants) do
    for %{"puuid" => puuid} = p <- participants, is_binary(puuid) do
      %{puuid: puuid, role: role(p["teamPosition"]), champion: p["championName"]}
    end
  end

  def participants(_raw_match), do: []

  defp role(position) when position in [nil, ""], do: nil
  defp role(position), do: position

  @doc "Lesbarer (deutscher) Fehlertext für die Oberfläche."
  @spec format_error(term()) :: String.t()
  def format_error(:rate_limited), do: "Riot-API: Rate-Limit erreicht"
  def format_error(:unauthorized), do: "Riot-API: API-Key ungültig oder abgelaufen"
  def format_error(:forbidden), do: "Riot-API: Zugriff verweigert (API-Key abgelaufen?)"
  def format_error(:not_found), do: "Riot-API: nicht gefunden"
  def format_error(:no_item_data), do: "Item-Daten (Data Dragon) nicht ladbar"
  def format_error({:http_error, status}), do: "Riot-API: HTTP #{status}"
  def format_error({:transport_error, reason}), do: "Netzwerkfehler: #{inspect(reason)}"
  def format_error({:crash, reason}), do: "Interner Fehler: #{inspect(reason, limit: 5)}"
  def format_error(reason), do: "Fehler: #{inspect(reason, limit: 5)}"
end
