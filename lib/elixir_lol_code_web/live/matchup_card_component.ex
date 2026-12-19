defmodule ElixirLolCodeWeb.MatchupCardComponent do
  @moduledoc """
  Matchup-Karte im Live-Spiel: „Dein Matchup: <eigener Champion> vs. <Gegner>“.

  Bekommt das fertige `LiveGame.Game` von der Eltern-LiveView. Gegner ist der per Heuristik
  bestimmte Lane-Gegner; der Nutzer kann per Klick jeden der Gegner-Champions wählen.
  Die Karte wird über die Shell `ElixirLolCode.Matchups` per `assign_async` geladen und nur
  neu berechnet, wenn sich Spieler, eigener Champion oder Gegner ändern.
  """
  use ElixirLolCodeWeb, :live_component

  import ElixirLolCodeWeb.MatchupComponents

  alias ElixirLolCode.Matchups
  alias ElixirLolCodeWeb.DDragon

  @impl true
  def mount(socket), do: {:ok, assign(socket, opponent: nil, loaded_key: nil, card: nil)}

  @impl true
  def update(%{game: game} = assigns, socket) do
    opponents = Matchups.opponents(game)
    me = game.me

    opponent =
      Matchups.select_opponent(opponents, socket.assigns.opponent) ||
        Matchups.default_opponent(opponents)

    socket =
      assign(socket,
        id: assigns.id,
        version: assigns.version,
        opponents: opponents,
        puuid: me && me.puuid,
        champion: me && me.champion_id,
        champion_name: me && me.champion_name
      )

    {:ok, load(socket, opponent)}
  end

  @impl true
  def handle_event("select_opponent", %{"opponent" => champion_id}, socket) do
    case Matchups.select_opponent(socket.assigns.opponents, champion_id) do
      nil -> {:noreply, socket}
      opponent -> {:noreply, load(socket, opponent)}
    end
  end

  defp load(socket, opponent) do
    %{puuid: puuid, champion: champion} = socket.assigns
    key = {puuid, champion, opponent}

    cond do
      socket.assigns.loaded_key == key ->
        socket

      is_nil(puuid) or is_nil(champion) or is_nil(opponent) ->
        assign(socket, opponent: opponent, loaded_key: key, card: nil)

      true ->
        socket
        |> assign(opponent: opponent, loaded_key: key)
        |> assign_async(:card, fn -> {:ok, %{card: Matchups.card(puuid, champion, opponent)}} end,
          reset: true
        )
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns, :opponent_name, opponent_name(assigns.opponents, assigns.opponent))

    ~H"""
    <section id={@id} class="rounded-2xl border border-amber-900/50 bg-slate-900/70 p-5">
      <div class="flex flex-wrap items-center gap-3">
        <img
          :if={@champion}
          src={DDragon.champion_icon_url(@version, @champion)}
          alt={@champion_name}
          class="h-10 w-10 rounded-lg bg-slate-800"
        />
        <h2 class="text-lg font-semibold text-slate-100">
          Dein Matchup: <span class="text-emerald-300">{@champion_name || "?"}</span>
          vs. <span class="text-rose-300">{@opponent_name || "?"}</span>
        </h2>
        <img
          :if={@opponent}
          src={DDragon.champion_icon_url(@version, @opponent)}
          alt={@opponent_name}
          class="h-10 w-10 rounded-lg bg-slate-800"
        />
      </div>

      <p class="mt-1 text-xs text-slate-500">
        Aus deinen gespeicherten Solo/Duo-Spielen, dazu – falls vorhanden – Meta-Werte aus
        Silber/Gold. Diffs = du minus Lane-Gegner.
      </p>

      <div :if={@opponents != []} class="mt-3">
        <.opponent_picker
          opponents={@opponents}
          selected={@opponent}
          version={@version}
          target={@myself}
        />
      </div>

      <p
        :if={is_nil(@opponent) and @opponents != []}
        id="matchup-pick-opponent"
        class="mt-4 text-sm text-slate-400"
      >
        Kein Lane-Gegner bestimmt – wähle oben deinen Gegner aus.
      </p>

      <p :if={@opponents == []} class="mt-4 text-sm text-slate-500">
        Keine bekannten Gegner-Champions in diesem Spiel.
      </p>

      <div :if={@card} class="mt-4">
        <.async_result :let={result} assign={@card}>
          <:loading>
            <div id="matchup-loading" class="flex items-center gap-3 py-6 text-sm text-slate-400">
              <div class="h-5 w-5 animate-spin rounded-full border-2 border-slate-700 border-t-amber-400" />
              Matchup wird ausgewertet…
            </div>
          </:loading>
          <:failed>
            <p id="matchup-error" class="text-sm text-rose-300">
              Die Matchup-Daten konnten nicht geladen werden.
            </p>
          </:failed>
          <.matchup_body card={result.card} static={result.static} />
        </.async_result>
      </div>
    </section>
    """
  end

  defp opponent_name(_opponents, nil), do: nil

  defp opponent_name(opponents, champion_id) do
    Enum.find_value(opponents, champion_id, &(&1.champion_id == champion_id && &1.champion_name))
  end
end
