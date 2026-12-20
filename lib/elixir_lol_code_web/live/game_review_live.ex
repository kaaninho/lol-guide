defmodule ElixirLolCodeWeb.GameReviewLive do
  @moduledoc """
  Spielauswertung einer Partie (`/summoners/:platform/:riot_id/games/:match_id`): Kopf,
  Hinweise, alle Vergleichszeilen mit Herkunft und der Build-Vergleich (`PostGame.review/2`);
  dazu „Deine Ziele“ – das Spiel gegen die aktiven Trainingsziele (`Goals.game_results/2`).

  Nur gespeicherte Solo/Duo-Spiele getrackter Spieler – keine Riot-Anfrage. Fehlt das Spiel
  noch (Sync läuft), wird nach dem nächsten abgeschlossenen Sync (PubSub) erneut geladen.
  """
  use ElixirLolCodeWeb, :live_view

  alias ElixirLolCode.{Champions, Deaths, Goals, PostGame, Sync}
  alias ElixirLolCodeWeb.{DeathsComponents, GoalsComponents, PostGameComponents, SummonerPath}
  alias Phoenix.LiveView.AsyncResult

  @impl true
  def mount(
        %{"platform" => platform, "riot_id" => slug, "match_id" => match_id},
        _session,
        socket
      ) do
    riot_id = SummonerPath.from_slug(slug)

    socket =
      socket
      |> assign(:page_title, "Auswertung #{match_id}")
      |> assign(:riot_id, riot_id)
      |> assign(:match_id, match_id)
      |> assign(:profile_path, ~p"/summoners/#{platform}/#{slug}")
      |> assign(:goals_path, ~p"/summoners/#{platform}/#{slug}/goals")
      |> assign(:now, DateTime.utc_now())

    case PostGame.find_player(riot_id, platform) do
      {:ok, player} ->
        if connected?(socket), do: :ok = Sync.subscribe(player.puuid)

        {:ok,
         socket
         |> assign(:player, player)
         |> load_review()}

      {:error, reason} ->
        {:ok,
         socket
         |> assign(:player, nil)
         |> assign(:review, AsyncResult.failed(AsyncResult.loading(), {:error, reason}))}
    end
  end

  defp load_review(socket) do
    %{player: %{puuid: puuid}, match_id: match_id} = socket.assigns

    socket
    |> assign_async(:review, fn ->
      case PostGame.review(puuid, match_id) do
        {:ok, review} -> {:ok, %{review: review}}
        {:error, reason} -> {:error, reason}
      end
    end)
    |> assign_async(:goal_results, fn ->
      case Goals.game_results(puuid, match_id) do
        {:ok, results} -> {:ok, %{goal_results: results}}
        {:error, reason} -> {:error, reason}
      end
    end)
    |> assign_async(:deaths, fn ->
      case Deaths.game(puuid, match_id) do
        {:ok, deaths} -> {:ok, %{deaths: %{list: deaths, names: Champions.names()}}}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  @impl true
  def handle_info({:sync_status, %{state: state}}, socket) when state in [:idle, :error] do
    if socket.assigns.review.ok?,
      do: {:noreply, socket},
      else: {:noreply, socket |> assign(:now, DateTime.utc_now()) |> load_review()}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div id="game-review" class="space-y-4">
      <.link navigate={@profile_path} class="text-sm text-emerald-400 hover:text-emerald-300">
        ← Spiele von {@riot_id}
      </.link>

      <.async_result :let={review} assign={@review}>
        <:loading>
          <p id="game-review-loading" class="py-16 text-center text-slate-400">
            Auswertung wird geladen …
          </p>
        </:loading>
        <:failed :let={failure}>
          <div
            id="game-review-error"
            class="mx-auto mt-10 max-w-lg rounded-2xl border border-slate-800 bg-slate-900/70 p-6 text-center"
          >
            <h1 class="text-lg font-semibold text-slate-100">{error_title(failure)}</h1>
            <p class="mt-2 text-sm text-slate-400">{error_text(failure)}</p>
          </div>
        </:failed>

        <section class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 sm:p-5">
          <h1 class="mb-3 text-sm font-semibold uppercase tracking-wider text-slate-400">
            Spielauswertung
          </h1>
          <PostGameComponents.head review={review} now={@now} large />
          <PostGameComponents.status_note review={review} />
          <.live_component
            :if={review.status != :remake}
            module={ElixirLolCodeWeb.PickFeedbackComponent}
            id="review-pick-feedback-line"
            puuid={@player.puuid}
            match_id={@match_id}
          />
        </section>

        <GoalsComponents.review_section
          :if={review.status != :remake}
          result={@goal_results}
          goals_path={@goals_path}
        />

        <div :if={review.status != :remake} class="grid gap-4 lg:grid-cols-3">
          <section class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 lg:col-span-1">
            <PostGameComponents.hint_list review={review} id="review-hints" />
          </section>
          <section class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4 lg:col-span-2">
            <PostGameComponents.comparison_list
              id="review-rows"
              comparisons={review.comparisons}
            />
          </section>
        </div>

        <PostGameComponents.build_section :if={review.status != :remake} review={review} />

        <.async_result :let={deaths} :if={review.status != :remake} assign={@deaths}>
          <DeathsComponents.game_deaths deaths={deaths.list} names={deaths.names} />
        </.async_result>
      </.async_result>
    </div>
    """
  end

  defp error_title({:error, :not_tracked}), do: "Spieler nicht gespeichert"
  defp error_title({:error, :invalid_riot_id}), do: "Ungültige Riot-ID"
  defp error_title({:error, :not_found}), do: "Spiel nicht gefunden"
  defp error_title(_failure), do: "Konnte nicht geladen werden"

  defp error_text({:error, :not_tracked}),
    do: "Öffne zuerst das Profil – danach werden die Solo/Duo-Spiele gespeichert und ausgewertet."

  defp error_text({:error, :invalid_riot_id}), do: "Eine Riot-ID sieht so aus: Name#TAG."

  defp error_text({:error, :not_found}),
    do:
      "Ausgewertet werden nur gespeicherte Solo/Duo-Spiele. Ist das Spiel gerade erst zu Ende, " <>
        "erscheint die Auswertung nach dem nächsten Sync automatisch."

  defp error_text(_failure), do: "Bitte später erneut versuchen."
end
