defmodule ElixirLolCode.Sync.Core do
  @moduledoc """
  Functional Core: alle Entscheidungen des Match-Syncs (rein, keine Zeit, kein IO).

  ## Modi

    * `:incremental` – von den neuesten Match-IDs abwärts, bis eine Seite bereits
      gespeicherte IDs enthält, die Historie endet oder `limit` Positionen geprüft sind
      (Default 100). Läuft beim Tracken, manuell und periodisch (Auto-Sync).
    * `:backfill` – lädt die Historie bis `backfill_target` (Default 1000) Positionen;
      gespeicherte IDs werden übersprungen, aber nicht als Abbruchgrund gewertet.
      Ein unterbrochener Backfill setzt bei `backfilled_count` fort (neue Matches
      verschieben Positionen nur nach hinten → Überlappung, aber keine Lücke).

  Gespeichert wird nur Ranked Solo/Duo (queue 420).
  """

  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Sync.{Run, Status}

  @solo_duo_queue 420
  @max_page_size 100
  @default_incremental_limit 100

  @type mode :: Status.mode()

  @doc "Queue-ID von Ranked Solo/Duo."
  @spec solo_duo_queue() :: 420
  def solo_duo_queue, do: @solo_duo_queue

  # -- Läufe -------------------------------------------------------------------

  @doc """
  Neuer Lauf für einen getrackten Spieler.

  Optionen: `:page_size` (≤ 100, Default 100), `:limit` (nur `:incremental`,
  Default #{@default_incremental_limit}).
  """
  @spec new_run(mode(), TrackedPlayer.t(), keyword()) :: Run.t()
  def new_run(mode, tracked, opts \\ [])

  def new_run(:incremental, %TrackedPlayer{}, opts) do
    %Run{
      mode: :incremental,
      limit: Keyword.get(opts, :limit, @default_incremental_limit),
      page_size: page_size(opts)
    }
  end

  def new_run(:backfill, %TrackedPlayer{} = tracked, opts) do
    target = tracked.backfill_target

    start =
      cond do
        tracked.backfill_done -> 0
        tracked.backfilled_count >= target -> 0
        true -> tracked.backfilled_count
      end

    %Run{mode: :backfill, limit: target, start: start, page_size: page_size(opts)}
  end

  defp page_size(opts), do: opts |> Keyword.get(:page_size, @max_page_size) |> min(@max_page_size)

  @doc "Parameter der nächsten match-v5-ID-Seite (immer nur Solo/Duo)."
  @spec page_opts(Run.t()) :: %{
          start: non_neg_integer(),
          count: pos_integer(),
          queue: 420,
          start_time: nil
        }
  def page_opts(%Run{} = run) do
    %{
      start: run.start,
      count: run.page_size |> min(run.limit - run.start) |> max(1),
      queue: @solo_duo_queue,
      start_time: nil
    }
  end

  @doc "Ist vor der ersten Seite schon nichts zu tun (z. B. `limit` 0)?"
  @spec done?(Run.t()) :: boolean()
  def done?(%Run{done: done, start: start, limit: limit}), do: done or start >= limit

  @doc "IDs der Seite, die noch nicht gespeichert sind (Reihenfolge bleibt, ohne Duplikate)."
  @spec new_ids([String.t()], MapSet.t(String.t())) :: [String.t()]
  def new_ids(page_ids, stored) do
    page_ids |> Enum.reject(&MapSet.member?(stored, &1)) |> Enum.uniq()
  end

  @doc """
  Verbucht eine geholte Seite: rückt `start` vor und entscheidet, ob eine weitere Seite
  nötig ist. Schluss ist, wenn

    * die Seite kürzer als angefragt ist (Ende der Historie),
    * `limit` erreicht ist (Backfill-Ziel bzw. Incremental-Obergrenze), oder
    * ein `:incremental`-Lauf auf bereits gespeicherte IDs trifft.
  """
  @spec after_page(Run.t(), [String.t()], [String.t()]) :: Run.t()
  def after_page(%Run{} = run, page_ids, new_ids) do
    requested = page_opts(run).count
    start = run.start + length(page_ids)
    end_of_history = length(page_ids) < requested
    limit_reached = start >= run.limit
    hit_stored = run.mode == :incremental and length(new_ids) < length(page_ids)

    %{
      run
      | start: start,
        done: end_of_history or limit_reached or hit_stored,
        complete: end_of_history or limit_reached
    }
  end

  @doc "Verbucht ein einzelnes Match als gespeichert oder übersprungen."
  @spec record(Run.t(), :stored | :failed) :: Run.t()
  def record(%Run{} = run, :stored), do: %{run | fetched: run.fetched + 1}
  def record(%Run{} = run, :failed), do: %{run | failed: run.failed + 1}

  @doc """
  Wie viele Matches sich mit `requests` Anfragen ungefähr laden lassen: pro Match
  Match + Timeline (2), dazu eine ID-Seite pro 100 Matches.
  """
  @spec matches_for_requests(non_neg_integer()) :: non_neg_integer()
  def matches_for_requests(requests) when is_integer(requests) and requests >= 0,
    do: div(requests * 100, 201)

  @doc "Nur Ranked-Solo/Duo-Matches werden gespeichert (Schutz gegen falsche Filter)."
  @spec storable?(map()) :: boolean()
  def storable?(%{"info" => %{"queueId" => @solo_duo_queue}}), do: true
  def storable?(_raw_match), do: false

  @doc "Fehler, die den ganzen Lauf abbrechen (statt nur ein Match zu überspringen)."
  @spec fatal?(term()) :: boolean()
  def fatal?(reason), do: reason in [:unauthorized, :forbidden]

  # -- Laufsteuerung pro Spieler ---------------------------------------------

  @doc """
  Ein Lauf wird angefordert, während evtl. schon einer läuft.

    * nichts läuft → `{:start, requested}`
    * derselbe Modus läuft → ignorieren (`pending` bleibt)
    * anderer Modus läuft → danach ausführen (`{:pending, requested}`)
  """
  @spec request(running :: mode() | nil, pending :: mode() | nil, requested :: mode()) ::
          {:start, mode()} | {:pending, mode() | nil}
  def request(nil, _pending, requested), do: {:start, requested}
  def request(running, pending, running), do: {:pending, pending}
  def request(_running, _pending, requested), do: {:pending, requested}

  # -- Status ------------------------------------------------------------------

  @doc "Status ohne laufenden Sync (z. B. kein Worker aktiv)."
  @spec idle_status(String.t(), TrackedPlayer.t() | nil, non_neg_integer(), DateTime.t()) ::
          Status.t()
  def idle_status(puuid, tracked, stored_total, now) do
    %Status{puuid: puuid, stored_total: stored_total, updated_at: now}
    |> put_tracked(tracked)
  end

  @doc "Status während eines Laufs."
  @spec running_status(TrackedPlayer.t(), Run.t(), non_neg_integer(), DateTime.t()) ::
          Status.t()
  def running_status(%TrackedPlayer{} = tracked, %Run{} = run, stored_total, now) do
    %Status{
      puuid: tracked.puuid,
      state: if(run.mode == :backfill, do: :backfilling, else: :syncing),
      mode: run.mode,
      fetched: run.fetched,
      stored_total: stored_total,
      updated_at: now
    }
    |> put_tracked(tracked)
    |> Map.put(:target, run.limit)
  end

  @doc "Status nach erfolgreichem Ende eines Laufs (`tracked` = aktualisierter Spieler)."
  @spec finished_status(TrackedPlayer.t(), Run.t(), non_neg_integer(), DateTime.t()) ::
          Status.t()
  def finished_status(%TrackedPlayer{} = tracked, %Run{} = run, stored_total, now) do
    %{running_status(tracked, run, stored_total, now) | state: :idle}
  end

  @doc "Status nach einem abgebrochenen Lauf."
  @spec failed_status(TrackedPlayer.t(), Run.t() | nil, term(), non_neg_integer(), DateTime.t()) ::
          Status.t()
  def failed_status(%TrackedPlayer{} = tracked, run, reason, stored_total, now) do
    base =
      case run do
        %Run{} -> running_status(tracked, run, stored_total, now)
        nil -> idle_status(tracked.puuid, tracked, stored_total, now)
      end

    %{base | state: :error, error: reason}
  end

  @doc "Übernimmt die Einstellungen eines (aktualisierten) TrackedPlayers in den Status."
  @spec put_tracked(Status.t(), TrackedPlayer.t() | nil) :: Status.t()
  def put_tracked(%Status{} = status, nil), do: status

  def put_tracked(%Status{} = status, %TrackedPlayer{} = tracked) do
    %{
      status
      | auto_sync: tracked.auto_sync,
        backfill_done: tracked.backfill_done,
        target: status.target || tracked.backfill_target
    }
  end

  @doc "Fortschritt in Prozent (0..100) oder nil, wenn kein Ziel bekannt ist."
  @spec progress_percent(Status.t()) :: non_neg_integer() | nil
  def progress_percent(%Status{target: target}) when target in [nil, 0], do: nil

  def progress_percent(%Status{stored_total: stored, target: target}),
    do: min(100, div(stored * 100, target))

  # -- TrackedPlayer -----------------------------------------------------------

  @doc "Änderungen am TrackedPlayer nach einer verarbeiteten Seite (Backfill: Resume-Punkt)."
  @spec page_changes(Run.t()) :: map()
  def page_changes(%Run{mode: :backfill} = run), do: %{backfilled_count: run.start}
  def page_changes(%Run{}), do: %{}

  @doc "Änderungen am TrackedPlayer nach erfolgreichem Ende eines Laufs."
  @spec finished_changes(Run.t(), DateTime.t()) :: map()
  def finished_changes(%Run{mode: :backfill} = run, now) do
    %{backfilled_count: run.start, backfill_done: run.complete, last_synced_at: now}
  end

  def finished_changes(%Run{}, now), do: %{last_synced_at: now}

  # -- Auto-Sync ---------------------------------------------------------------

  @doc """
  Soll beim Tracken (Profil aufgerufen) ein Incremental-Sync starten? Nur wenn der
  letzte Sync mindestens `min_age_ms` her ist (wiederholte Aufrufe sparen Requests).
  """
  @spec sync_on_track?(TrackedPlayer.t(), DateTime.t(), non_neg_integer()) :: boolean()
  def sync_on_track?(%TrackedPlayer{last_synced_at: nil}, _now, _min_age_ms), do: true

  def sync_on_track?(%TrackedPlayer{last_synced_at: at}, now, min_age_ms),
    do: elapsed_ms(at, now) >= min_age_ms

  @doc """
  Spieler mit `auto_sync`, deren letzter Sync mindestens `interval_ms` zurückliegt
  (oder die noch nie synchronisiert wurden).
  """
  @spec due_for_auto_sync([TrackedPlayer.t()], DateTime.t(), pos_integer()) ::
          [TrackedPlayer.t()]
  def due_for_auto_sync(players, now, interval_ms) do
    Enum.filter(players, fn
      %TrackedPlayer{auto_sync: true, last_synced_at: nil} -> true
      %TrackedPlayer{auto_sync: true, last_synced_at: at} -> elapsed_ms(at, now) >= interval_ms
      _ -> false
    end)
  end

  defp elapsed_ms(%DateTime{} = at, now), do: DateTime.diff(now, at, :millisecond)

  @doc """
  Standardspieler der App (z. B. für die Navigation): der „eigene“ Spieler unter den
  getrackten. Nur Spieler mit Name und Tag kommen in Frage; bevorzugt mit `auto_sync`,
  dann mit der weitesten geladenen Historie (`backfilled_count`), bei Gleichstand nach PUUID.
  `nil`, wenn es keinen gibt.
  """
  @spec default_player([TrackedPlayer.t()]) :: TrackedPlayer.t() | nil
  def default_player(players) do
    players
    |> Enum.filter(&named?/1)
    |> Enum.min_by(&{not &1.auto_sync, -&1.backfilled_count, &1.puuid}, fn -> nil end)
  end

  defp named?(%TrackedPlayer{game_name: name, tag_line: tag}),
    do: is_binary(name) and name != "" and is_binary(tag) and tag != ""

  @doc "Wie oft der Scheduler prüft: höchstens jede Minute, nie seltener als das Intervall."
  @spec tick_ms(pos_integer()) :: pos_integer()
  def tick_ms(interval_ms), do: interval_ms |> min(60_000) |> max(1)
end
