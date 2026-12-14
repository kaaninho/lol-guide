defmodule ElixirLolCode.Adapters.MatchStoreMemory do
  @moduledoc """
  In-Memory-Adapter für `ElixirLolCode.Ports.MatchStore` (nur Tests).

  Globaler, benannter Agent (in `test/test_helper.exs` gestartet) → Tests, die ihn
  nutzen, müssen `async: false` sein und im `setup` `reset/0` aufrufen.
  """
  @behaviour ElixirLolCode.Ports.MatchStore

  use Agent

  alias ElixirLolCode.Matches.{PlayerGame, TrackedPlayer}

  @empty %{matches: %{}, tracked: %{}}

  def start_link(_opts \\ []), do: Agent.start_link(fn -> @empty end, name: __MODULE__)

  @doc "Leert den Speicher."
  def reset, do: Agent.update(__MODULE__, fn _ -> @empty end)

  @doc "Testhilfe: legt PlayerGames direkt ab (ohne Roh-JSON)."
  @spec put_games([PlayerGame.t()]) :: :ok
  def put_games(games) do
    games
    |> Enum.group_by(& &1.match_id)
    |> Enum.each(fn {match_id, match_games} -> store_match(match_id, %{}, nil, match_games) end)
  end

  @impl true
  def raw_matches(match_ids) do
    stored = Agent.get(__MODULE__, & &1.matches)

    for id <- match_ids, entry = Map.get(stored, id), entry.raw_match != %{}, into: %{} do
      {id, entry.raw_match}
    end
  end

  @impl true
  def raw_timelines(match_ids) do
    stored = Agent.get(__MODULE__, & &1.matches)

    for id <- match_ids,
        entry = Map.get(stored, id),
        entry.raw_timeline not in [nil, %{}],
        into: %{},
        do: {id, entry.raw_timeline}
  end

  @impl true
  def participant_damage(opts \\ []) do
    queue_id = Keyword.get(opts, :queue_id, 420)

    for entry <- Agent.get(__MODULE__, &Map.values(&1.matches)),
        match_queue_id(entry) == queue_id,
        participant <- participants(entry.raw_match) do
      %{
        champion_name: string_or_nil(participant["championName"]),
        physical: damage_or_nil(participant["physicalDamageDealtToChampions"]),
        magic: damage_or_nil(participant["magicDamageDealtToChampions"]),
        true_damage: damage_or_nil(participant["trueDamageDealtToChampions"])
      }
    end
  end

  @impl true
  def count_matches(opts \\ []) do
    queue_id = Keyword.get(opts, :queue_id, 420)

    __MODULE__
    |> Agent.get(&Map.values(&1.matches))
    |> Enum.count(&(match_queue_id(&1) == queue_id))
  end

  # Wie MatchStoreEcto: Queue des Matches = Queue des ersten PlayerGames.
  defp match_queue_id(%{games: [first | _]}), do: first.queue_id
  defp match_queue_id(_entry), do: nil

  defp participants(%{"info" => %{"participants" => participants}}) when is_list(participants),
    do: Enum.filter(participants, &is_map/1)

  defp participants(_raw_match), do: []

  defp string_or_nil(value) when is_binary(value) and value != "", do: value
  defp string_or_nil(_value), do: nil

  defp damage_or_nil(value) when is_integer(value) and value >= 0, do: value
  defp damage_or_nil(_value), do: nil

  @impl true
  def stored_match_ids(match_ids) do
    stored = Agent.get(__MODULE__, & &1.matches)
    match_ids |> Enum.filter(&Map.has_key?(stored, &1)) |> MapSet.new()
  end

  @impl true
  def store_match(match_id, raw_match, raw_timeline, player_games) do
    Agent.update(__MODULE__, fn state ->
      entry = %{raw_match: raw_match, raw_timeline: raw_timeline, games: player_games}
      update_in(state.matches, &Map.put_new(&1, match_id, entry))
    end)
  end

  @impl true
  def player_games(puuid, opts \\ []) do
    queue_id = Keyword.get(opts, :queue_id, 420)
    since = Keyword.get(opts, :since)

    __MODULE__
    |> Agent.get(& &1.matches)
    |> Map.values()
    |> Enum.flat_map(& &1.games)
    |> Enum.filter(&(&1.puuid == puuid and &1.queue_id == queue_id))
    |> Enum.filter(
      &(is_nil(since) or (&1.ended_at && DateTime.compare(&1.ended_at, since) != :lt))
    )
    |> Enum.sort_by(&sort_key/1, :desc)
    |> then(fn games ->
      case Keyword.get(opts, :limit) do
        nil -> games
        limit -> Enum.take(games, limit)
      end
    end)
  end

  # Wie MatchStoreEcto: ended_at absteigend (nil zuletzt), bei Gleichstand match_id absteigend.
  defp sort_key(%PlayerGame{ended_at: nil} = game), do: {0, game.match_id}

  defp sort_key(%PlayerGame{ended_at: ended_at} = game),
    do: {DateTime.to_unix(ended_at, :millisecond), game.match_id}

  @impl true
  def count_player_games(puuid, opts \\ []), do: length(player_games(puuid, opts))

  @impl true
  def upsert_tracked_player(%TrackedPlayer{} = player) do
    Agent.get_and_update(__MODULE__, fn state ->
      merged =
        case Map.get(state.tracked, player.puuid) do
          nil ->
            player

          existing ->
            %{
              existing
              | game_name: player.game_name,
                tag_line: player.tag_line,
                platform: player.platform
            }
        end

      {{:ok, merged}, put_in(state, [:tracked, player.puuid], merged)}
    end)
  end

  @impl true
  def get_tracked_player(puuid), do: Agent.get(__MODULE__, &Map.get(&1.tracked, puuid))

  @impl true
  def find_tracked_player(game_name, tag_line, platform) do
    name = String.downcase(game_name)
    tag = String.downcase(tag_line)

    __MODULE__
    |> Agent.get(&Map.values(&1.tracked))
    |> Enum.find(fn p ->
      p.platform == platform and is_binary(p.game_name) and is_binary(p.tag_line) and
        String.downcase(p.game_name) == name and String.downcase(p.tag_line) == tag
    end)
  end

  @impl true
  def list_tracked_players(opts \\ []) do
    players = Agent.get(__MODULE__, &Map.values(&1.tracked))

    case Keyword.fetch(opts, :auto_sync) do
      {:ok, value} -> Enum.filter(players, &(&1.auto_sync == value))
      :error -> players
    end
    |> Enum.sort_by(& &1.puuid)
  end

  @impl true
  def update_tracked_player(puuid, changes) do
    Agent.get_and_update(__MODULE__, fn state ->
      case Map.get(state.tracked, puuid) do
        nil ->
          {{:error, :not_found}, state}

        existing ->
          updated = struct(existing, changes)
          {{:ok, updated}, put_in(state, [:tracked, puuid], updated)}
      end
    end)
  end
end
