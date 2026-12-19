defmodule ElixirLolCodeWeb.SearchLive do
  @moduledoc "Suchseite (`/search`): Suche nach einer Riot-ID."
  use ElixirLolCodeWeb, :live_view

  alias ElixirLolCode.Profiles.Core
  alias ElixirLolCodeWeb.SummonerPath

  @default_platform "euw1"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Suche")
     |> assign(:platforms, Core.platforms())
     |> assign(:error, nil)
     |> assign(:form, to_form(%{"riot_id" => "", "platform" => @default_platform}))}
  end

  @impl true
  def handle_event("search", %{"riot_id" => riot_id, "platform" => platform} = params, socket) do
    case SummonerPath.to_slug(riot_id) do
      {:ok, slug} ->
        {:noreply, push_navigate(socket, to: ~p"/summoners/#{platform}/#{slug}")}

      :error ->
        {:noreply,
         socket
         |> assign(:form, to_form(params))
         |> assign(:error, "Bitte eine Riot-ID wie Name#TAG eingeben.")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section class="mx-auto max-w-xl pt-10 sm:pt-20">
      <h1 class="text-center text-4xl font-bold tracking-tight text-slate-100 sm:text-5xl">
        Rift<span class="text-emerald-400">Ledger</span>
      </h1>
      <p class="mt-3 text-center text-slate-400">
        Beschwörer per Riot-ID suchen – Rang, letzte Spiele und Erkenntnisse aus deiner Historie.
      </p>

      <.form
        for={@form}
        id="search-form"
        phx-submit="search"
        class="mt-10 flex flex-col gap-3 rounded-2xl border border-slate-800 bg-slate-900/70 p-4 shadow-xl sm:flex-row"
      >
        <label for="riot_id" class="sr-only">Riot-ID</label>
        <input
          id="riot_id"
          name="riot_id"
          type="text"
          value={@form[:riot_id].value}
          placeholder="Name#TAG"
          autocomplete="off"
          class="flex-1 rounded-lg border border-slate-700 bg-slate-950 px-4 py-3 text-slate-100 placeholder-slate-500 focus:border-emerald-500 focus:ring-emerald-500"
        />
        <label for="platform" class="sr-only">Server</label>
        <select
          id="platform"
          name="platform"
          class="rounded-lg border border-slate-700 bg-slate-950 px-3 py-3 uppercase text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
        >
          {Phoenix.HTML.Form.options_for_select(@platforms, @form[:platform].value)}
        </select>
        <button
          type="submit"
          class="rounded-lg bg-emerald-500 px-6 py-3 font-semibold text-slate-950 transition hover:bg-emerald-400"
        >
          Suchen
        </button>
      </.form>

      <p :if={@error} id="search-error" class="mt-3 text-center text-sm text-rose-400">
        {@error}
      </p>
    </section>
    """
  end
end
