defmodule ElixirLolCode.Adapters.CrawlStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.CrawlStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  """
  @behaviour ElixirLolCode.Ports.CrawlStore

  use Agent

  alias ElixirLolCode.MetaCrawl.{MatchJob, Player}

  @max_attempts 3
  # `changed`: Zeitpunkt der letzten Änderung je Match-ID (Einreihen/Abschluss).
  @empty %{players: %{}, jobs: %{}, changed: %{}, seq: 0, state: %{}}

  def start_link(_opts \\ []), do: Agent.start_link(fn -> @empty end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> @empty end)

  @impl true
  def upsert_players(players) do
    Agent.update(__MODULE__, fn state ->
      Enum.reduce(players, state, fn %Player{} = player, state ->
        update_in(state, [:players], fn all ->
          Map.update(
            all,
            player.puuid,
            player,
            &%{&1 | tier: player.tier, division: player.division}
          )
        end)
      end)
    end)
  end

  @impl true
  def update_player(%Player{} = player) do
    Agent.update(__MODULE__, &put_in(&1, [:players, player.puuid], player))
  end

  @impl true
  def get_player(puuid), do: Agent.get(__MODULE__, &Map.get(&1.players, puuid))

  @impl true
  def due_players(now, limit) do
    __MODULE__
    |> Agent.get(&Map.values(&1.players))
    |> Enum.filter(&(is_nil(&1.next_crawl_at) or DateTime.compare(&1.next_crawl_at, now) != :gt))
    |> Enum.sort_by(&{-&1.priority, due_key(&1.next_crawl_at)})
    |> Enum.take(limit)
  end

  @impl true
  def due_players_in(now, priorities, limit) do
    __MODULE__
    |> Agent.get(&Map.values(&1.players))
    |> Enum.filter(&(&1.priority in priorities))
    |> Enum.filter(&(is_nil(&1.next_crawl_at) or DateTime.compare(&1.next_crawl_at, now) != :gt))
    |> Enum.sort_by(&{-&1.priority, due_key(&1.next_crawl_at)})
    |> Enum.take(limit)
  end

  @impl true
  def enqueue_matches(jobs) do
    Agent.get_and_update(__MODULE__, fn state ->
      Enum.reduce(jobs, {0, state}, fn %MatchJob{} = job, {count, state} ->
        if Map.has_key?(state.jobs, job.match_id) do
          {count, state}
        else
          seq = state.seq + 1
          job = %{job | status: :pending, attempts: 0}

          {count + 1,
           %{
             state
             | seq: seq,
               jobs: Map.put(state.jobs, job.match_id, {seq, job}),
               changed: Map.put(state.changed, job.match_id, DateTime.utc_now())
           }}
        end
      end)
    end)
  end

  @impl true
  def next_matches(limit) do
    __MODULE__
    |> Agent.get(&Map.values(&1.jobs))
    |> Enum.filter(fn {_seq, job} -> job.status == :pending end)
    |> Enum.sort_by(fn {seq, job} -> {-job.priority, seq} end)
    |> Enum.take(limit)
    |> Enum.map(fn {_seq, job} -> job end)
  end

  @impl true
  def finish_match(match_id, result) when result in [:done, :skipped, :failed] do
    Agent.update(__MODULE__, fn state ->
      case Map.fetch(state.jobs, match_id) do
        {:ok, {seq, job}} ->
          state
          |> put_in([:jobs, match_id], {seq, finish(job, result)})
          |> put_in([:changed, match_id], DateTime.utc_now())

        :error ->
          state
      end
    end)
  end

  @impl true
  def done_since(since) do
    Agent.get(__MODULE__, fn state ->
      Enum.count(state.jobs, fn {id, {_seq, job}} ->
        job.status == :done and
          case Map.get(state.changed, id) do
            %DateTime{} = at -> DateTime.compare(at, since) != :lt
            nil -> false
          end
      end)
    end)
  end

  @impl true
  def counts do
    Agent.get(__MODULE__, fn state ->
      by_status = state.jobs |> Map.values() |> Enum.frequencies_by(fn {_, job} -> job.status end)

      %{
        players: map_size(state.players),
        pending: Map.get(by_status, :pending, 0),
        done: Map.get(by_status, :done, 0),
        skipped: Map.get(by_status, :skipped, 0),
        failed: Map.get(by_status, :failed, 0)
      }
    end)
  end

  @impl true
  def prune_finished(cutoffs) when is_map(cutoffs) do
    Agent.get_and_update(__MODULE__, fn state ->
      gone =
        for {match_id, {_seq, job}} <- state.jobs,
            cutoff = Map.get(cutoffs, job.status),
            cutoff != nil,
            DateTime.before?(Map.fetch!(state.changed, match_id), cutoff),
            do: match_id

      state = %{
        state
        | jobs: Map.drop(state.jobs, gone),
          changed: Map.drop(state.changed, gone)
      }

      {length(gone), state}
    end)
  end

  @impl true
  def get_state(key), do: Agent.get(__MODULE__, &Map.get(&1.state, key))

  @impl true
  def put_state(key, value) when is_map(value) do
    Agent.update(__MODULE__, &put_in(&1, [:state, key], value))
  end

  defp finish(job, :failed) do
    attempts = job.attempts + 1

    %{
      job
      | attempts: attempts,
        status: if(attempts >= @max_attempts, do: :failed, else: :pending)
    }
  end

  defp finish(job, result), do: %{job | status: result}

  defp due_key(nil), do: {0, 0}
  defp due_key(at), do: {1, DateTime.to_unix(at, :microsecond)}
end
