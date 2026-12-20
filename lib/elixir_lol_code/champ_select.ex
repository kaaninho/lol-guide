defmodule ElixirLolCode.ChampSelect do
  @moduledoc """
  Imperative Shell der Hilfe in der Champion-Auswahl (Pick & Ban).

  - `session/0` – aktuelle Champion-Auswahl aus der lokalen League-Client-API (Port
    `ChampSelectClient`, nur lesend; Champion-IDs → Data-Dragon-IDs über `Champions`)
  - `suggestions/2` – Pick-, Konter- und Ban-Vorschläge für einen Spieler (`ChampSelect.Core`,
    Draft-Lage `ChampSelect.Draft`)

  Keine Riot-Anfragen: eigene Spiele aus dem `MatchStore` (SQLite), Meta-Werte aus `Meta`
  (Cache/SQLite), Champion-Daten und -Klassen aus Data Dragon (gecacht, `StaticData`).
  Namen von Mit- und Gegenspielern werden weder gelesen noch angezeigt – nur Champions.
  """

  alias ElixirLolCode.{Champions, Meta, MetaBoard, PickHelper, PostGame, StaticData}
  alias ElixirLolCode.ChampSelect.{Advice, Core, Draft, Session}
  alias ElixirLolCode.Matches.TrackedPlayer
  alias ElixirLolCode.Ports.{ChampSelectClient, MatchStore}

  @queue_id 420
  @fallback_version "16.24.1"

  @type error ::
          ChampSelectClient.error()
          | :invalid_session
          | {:exception, String.t()}
          | {:exit, term()}

  @doc """
  Aktuelle Champion-Auswahl. `{:error, :not_in_champ_select}` bzw.
  `{:error, :client_not_running}`, wenn keine läuft bzw. der Client aus ist.
  """
  @spec session() :: {:ok, Session.t()} | {:error, error()}
  def session do
    with {:ok, raw} <- safe_session() do
      Core.session(raw, Champions.ids_by_key())
    end
  end

  defp safe_session do
    ChampSelectClient.impl().session()
  rescue
    exception -> {:error, {:exception, Exception.message(exception)}}
  catch
    :exit, reason -> {:error, {:exit, reason}}
  end

  @doc "Schlüssel der für Vorschläge relevanten Session-Teile (siehe `Core.key/1`)."
  @spec key(Session.t()) :: term()
  defdelegate key(session), to: Core

  @doc """
  Pick- und Ban-Vorschläge für den Spieler `puuid` in der Session (siehe `ChampSelect.Core`).
  Lädt die eigenen Solo/Duo-Spiele und die nötigen Meta-Werte (lokal).
  """
  @spec suggestions(String.t(), Session.t()) :: Advice.t()
  def suggestions(puuid, %Session{} = session) do
    games = MatchStore.impl().player_games(puuid, queue_id: @queue_id)
    {role, role_source} = Core.role(session, games)

    meta_roles =
      for %{champion: champion, role: nil} <- session.enemies, into: %{} do
        {champion, meta_role(champion)}
      end

    {opponent, opponent_basis} = Core.lane_opponent(session, role, meta_roles)
    pool = Core.pool(games, role)
    reference = Core.ban_reference(session, games, role)

    pick_matchups =
      if opponent,
        do: for(%{champion: c} <- pool, do: {{c, opponent}, Meta.matchup(c, role, opponent)}),
        else: []

    pick_rates = pick_rates(role)

    # Je Kandidat EINE Abfrage aller Meta-Duelle gegen ihn, daraus die Referenz-Champions.
    ban_matchups =
      for %{champion: o} <- Core.ban_candidates(games, role, pick_rates),
          view <- Meta.matchups_against(o, role),
          ref <- reference,
          Core.normalize(ref) == Core.normalize(view.champion) do
        {{ref, o}, view}
      end

    names = Champions.names()

    draft =
      Draft.context(session, %{
        profiles: Meta.damage_profiles(),
        champions: StaticData.champions(version()),
        names: names
      })

    input = %{
      session: session,
      games: games,
      role: role,
      opponent: opponent,
      meta_champions: Map.new(pool, &{&1.champion, Meta.champion(&1.champion, role)}),
      meta_matchups: Map.new(pick_matchups ++ ban_matchups),
      meta_against: if(opponent, do: Meta.matchups_against(opponent, role), else: []),
      names: names,
      draft: draft,
      pick_rates: pick_rates
    }

    %Advice{
      role: role,
      role_source: role_source,
      opponent: opponent,
      opponent_basis: opponent_basis,
      picks: Core.picks(input),
      bans: Core.bans(input),
      counters: Core.counters(input),
      names: names,
      blind: blind(opponent, input)
    }
  end

  # Blind-Pick (`PickHelper.blind/2`), solange der Lane-Gegner unbekannt ist.
  defp blind(nil, %{role: role, session: session} = input) when is_binary(role) do
    PickHelper.blind(input.games,
      role: role,
      pick_rates: input.pick_rates,
      excluded: Core.taken(session),
      unavailable: MapSet.to_list(Core.unavailable(session)),
      focus: session.my_champion,
      names: input.names
    )
  end

  defp blind(_opponent, _input), do: nil

  # Meta-Pickraten (Silber/Gold) aller Champions in der Rolle, auch mit wenigen Spielen.
  defp pick_rates(nil), do: %{}

  defp pick_rates(role) do
    list = MetaBoard.tier_list(role: role)

    for row <- list.rows ++ list.low_sample_rows, is_number(row.pick_rate), into: %{} do
      {row.champion, row.pick_rate}
    end
  end

  defp version, do: Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)

  defp meta_role(champion) do
    case Meta.champion(champion, nil) do
      %{role: role} -> role
      nil -> nil
    end
  end

  @doc "Getrackter Spieler zu Riot-ID und Plattform (siehe `PostGame.find_player/2`)."
  @spec find_player(String.t(), String.t()) ::
          {:ok, TrackedPlayer.t()} | {:error, :not_tracked | :invalid_riot_id}
  defdelegate find_player(riot_id, platform), to: PostGame
end
