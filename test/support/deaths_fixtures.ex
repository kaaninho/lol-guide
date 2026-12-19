defmodule ElixirLolCode.DeathsFixtures do
  @moduledoc """
  Testhilfen für die Todes-Analyse: PlayerGames, synthetische 10er-Timelines und Tode.

  participantIds: 1 = PUUID-ME (Ahri), 2–5 = PUUID-A2…A5 (Mitspieler),
  6–10 = PUUID-E6…E10 (Gegner, 6 = Zed). Blau = 100 (IDs 1–5).
  """

  alias ElixirLolCode.Deaths.{Death, GameDeaths}
  alias ElixirLolCode.Matches.PlayerGame

  @doc "PlayerGame von PUUID-ME, passend zu `timeline/1`."
  def death_player_game(attrs \\ []) do
    allies =
      for id <- 2..5,
          do: %{
            puuid: "PUUID-A#{id}",
            game_name: "A#{id}",
            champion_name: "Ally#{id}",
            team_position: ""
          }

    enemies =
      for id <- 6..10 do
        champion = if id == 6, do: "Zed", else: "Enemy#{id}"
        %{puuid: "PUUID-E#{id}", game_name: "E#{id}", champion_name: champion, team_position: ""}
      end

    struct!(
      %PlayerGame{
        match_id: "EUW1_DEATH",
        puuid: "PUUID-ME",
        game_name: "Faker Fan",
        tag_line: "EUW",
        platform: "euw1",
        queue_id: 420,
        patch: "16.24",
        started_at: ~U[2026-11-02 18:00:00.000Z],
        ended_at: ~U[2026-11-02 18:30:00.000Z],
        duration_seconds: 1800,
        team_id: 100,
        team_position: "MIDDLE",
        champion_name: "Ahri",
        win: false,
        opponent_puuid: "PUUID-E6",
        opponent_champion_name: "Zed",
        allies: allies,
        enemies: enemies
      },
      attrs
    )
  end

  @doc "Roh-Timeline mit 10 Teilnehmern und den Frames `frames`."
  def timeline(frames) do
    puuids =
      ["PUUID-ME"] ++ for(id <- 2..5, do: "PUUID-A#{id}") ++ for(id <- 6..10, do: "PUUID-E#{id}")

    %{
      "metadata" => %{"participants" => puuids},
      "info" => %{
        "frameInterval" => 60_000,
        "participants" =>
          puuids
          |> Enum.with_index(1)
          |> Enum.map(fn {p, id} -> %{"participantId" => id, "puuid" => p} end),
        "frames" => frames
      }
    }
  end

  @doc """
  Ein Frame; `positions`: `%{participantId => {x, y}}` (fehlende Teilnehmer stehen in ihrer
  Basis-Ecke), `events`: Liste von Events.
  """
  def frame(timestamp, positions \\ %{}, events \\ []) do
    frames =
      Map.new(1..10, fn id ->
        {x, y} = Map.get(positions, id, if(id <= 5, do: {400, 400}, else: {14_400, 14_400}))

        {Integer.to_string(id),
         %{"participantId" => id, "totalGold" => 500, "position" => %{"x" => x, "y" => y}}}
      end)

    %{"timestamp" => timestamp, "participantFrames" => frames, "events" => events}
  end

  @doc "CHAMPION_KILL-Event."
  def kill(timestamp, killer, victim, assists \\ [], position \\ {7000, 7000}) do
    event = %{
      "type" => "CHAMPION_KILL",
      "timestamp" => timestamp,
      "killerId" => killer,
      "victimId" => victim,
      "assistingParticipantIds" => assists
    }

    case position do
      {x, y} -> Map.put(event, "position", %{"x" => x, "y" => y})
      nil -> event
    end
  end

  @doc "Ein gespeicherter Tod (für Store- und Auswertungs-Tests)."
  def death(match_id, minute, attrs \\ []) do
    struct!(
      %Death{
        match_id: match_id,
        at_ms: minute * 60_000 + 10_000,
        x: 7000,
        y: 7000,
        team_id: 100,
        killer_champion: "Zed",
        enemies: 1,
        allies_nearby: 0,
        traded: false
      },
      attrs
    )
  end

  @doc "GameDeaths mit den Toden `deaths`."
  def game_deaths(match_id, deaths, puuid \\ "PUUID-ME"),
    do: %GameDeaths{match_id: match_id, puuid: puuid, deaths: deaths}

  @doc """
  Legt ein Spiel von PUUID-ME im `MatchStoreMemory` ab: `deaths` = Liste von
  `{timestamp_ms, {x, y}}` (Killer Zed, keine Mitspieler in der Nähe); `timeline: false`
  speichert das Spiel ohne Timeline. Übrige Optionen sind PlayerGame-Felder.
  """
  def store_death_game(match_id, deaths, opts \\ []) do
    {with_timeline, attrs} = Keyword.pop(opts, :timeline, true)
    game = death_player_game([match_id: match_id] ++ attrs)

    raw_timeline =
      if with_timeline do
        events = Enum.map(deaths, fn {ts, pos} -> kill(ts, 6, 1, [], pos) end)
        timeline([frame(0), frame(1_800_000, %{}, events)])
      end

    :ok = ElixirLolCode.Adapters.MatchStoreMemory.store_match(match_id, %{}, raw_timeline, [game])
    game
  end
end
