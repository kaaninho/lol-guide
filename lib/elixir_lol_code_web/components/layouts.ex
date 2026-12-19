defmodule ElixirLolCodeWeb.Layouts do
  @moduledoc """
  This module holds different layouts used by your application.

  See the `layouts` directory for all templates available.
  The "root" layout is a skeleton rendered as part of the
  application router. The "app" layout is set as the default
  layout on both `use ElixirLolCodeWeb, :controller` and
  `use ElixirLolCodeWeb, :live_view`.

  Die App-Leiste (`nav_bar/1`) bekommt `@nav` vom `ElixirLolCodeWeb.NavHook`.

  `screen` ist ein schlichtes Vollbild-Layout OHNE Navigationsleiste (Zweitbildschirm);
  eine LiveView wählt es mit `{:ok, socket, layout: {ElixirLolCodeWeb.Layouts, :screen}}`.
  """
  use ElixirLolCodeWeb, :html

  alias ElixirLolCode.Profiles.Core, as: ProfilesCore
  alias ElixirLolCodeWeb.SummonerPath

  embed_templates "layouts/*"

  @default_platform "euw1"

  attr :nav, :map, required: true, doc: "siehe `ElixirLolCodeWeb.Nav`"

  @doc "Feste obere Leiste: Logo, Bereiche, Spieler-Links und Suchfeld."
  def nav_bar(assigns) do
    player = assigns.nav.player

    assigns =
      assigns
      |> assign(:links, player_links(player))
      |> assign(:player_label, player && SummonerPath.from_slug(player.slug))
      |> assign(:platforms, ProfilesCore.platforms())
      |> assign(:platform, (player && player.platform) || @default_platform)

    ~H"""
    <header
      id="nav-bar"
      class="sticky top-0 z-40 border-b border-slate-800 bg-slate-950/90 px-4 backdrop-blur sm:px-6 lg:px-8"
    >
      <div class="mx-auto flex max-w-6xl flex-wrap items-center gap-x-4 gap-y-1 py-2">
        <.link navigate={~p"/"} class="shrink-0 text-lg font-bold tracking-tight text-slate-100">
          Rift<span class="text-emerald-400">Ledger</span>
        </.link>

        <nav
          aria-label="Hauptnavigation"
          class="order-last -mx-1 flex w-full items-center gap-1 overflow-x-auto pb-1 lg:order-none lg:mx-0 lg:w-auto lg:pb-0"
        >
          <.nav_link id="nav-overview" to={~p"/"} active={@nav.active == :overview}>
            Übersicht
          </.nav_link>
          <span
            :if={@player_label}
            id="nav-player"
            title={"Spieler-Links für #{@player_label}"}
            class="ml-1 max-w-[9rem] shrink-0 truncate rounded bg-slate-800/70 px-2 py-0.5 text-xs text-slate-400"
          >
            {@player_label}
          </span>
          <.nav_link
            :for={{id, label, section, to} <- @links}
            id={id}
            to={to}
            active={@nav.active == section}
          >
            {label}
          </.nav_link>
          <.nav_link id="nav-meta" to={~p"/meta"} active={@nav.active == :meta}>Meta</.nav_link>
        </nav>

        <form
          id="nav-search-form"
          phx-submit="nav-search"
          class="ml-auto flex min-w-0 flex-1 items-center justify-end gap-1 sm:flex-none"
        >
          <label for="nav-riot-id" class="sr-only">Riot-ID</label>
          <input
            id="nav-riot-id"
            name="riot_id"
            type="text"
            placeholder="Name#TAG"
            autocomplete="off"
            class="w-full min-w-0 rounded-lg border border-slate-700 bg-slate-900 px-2 py-1 text-sm text-slate-100 placeholder-slate-500 focus:border-emerald-500 focus:ring-emerald-500 sm:w-40"
          />
          <label for="nav-platform" class="sr-only">Server</label>
          <select
            id="nav-platform"
            name="platform"
            class="rounded-lg border border-slate-700 bg-slate-900 py-1 pl-2 pr-7 text-sm uppercase text-slate-100 focus:border-emerald-500 focus:ring-emerald-500"
          >
            {Phoenix.HTML.Form.options_for_select(@platforms, @platform)}
          </select>
          <button
            type="submit"
            aria-label="Suchen"
            class="shrink-0 rounded-lg bg-emerald-500 px-2 py-1 text-slate-950 hover:bg-emerald-400"
          >
            <.icon name="hero-magnifying-glass" class="h-4 w-4" />
          </button>
        </form>

        <.link
          id="nav-settings"
          navigate={~p"/settings"}
          aria-current={@nav.active == :settings && "page"}
          title="Einstellungen"
          class={[
            "flex shrink-0 items-center gap-1 rounded-lg px-2 py-1.5 text-sm transition",
            if(@nav.active == :settings,
              do: "bg-emerald-500/15 font-semibold text-emerald-300",
              else: "text-slate-300 hover:bg-slate-800/60 hover:text-emerald-300"
            )
          ]}
        >
          <.icon name="hero-cog-6-tooth" class="h-4 w-4" />
          <span class="hidden sm:inline">Einstellungen</span>
        </.link>
      </div>
    </header>
    """
  end

  attr :id, :string, required: true
  attr :to, :string, required: true
  attr :active, :boolean, default: false
  slot :inner_block, required: true

  defp nav_link(assigns) do
    ~H"""
    <.link
      id={@id}
      navigate={@to}
      aria-current={@active && "page"}
      class={[
        "shrink-0 whitespace-nowrap rounded-lg px-3 py-1.5 text-sm transition",
        if(@active,
          do: "bg-emerald-500/15 font-semibold text-emerald-300",
          else: "text-slate-300 hover:bg-slate-800/60 hover:text-emerald-300"
        )
      ]}
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  defp player_links(nil), do: []

  defp player_links(%{platform: platform, slug: slug}) do
    base = ~p"/summoners/#{platform}/#{slug}"

    [
      {"nav-live", "Live", :live, base <> "/live"},
      {"nav-games", "Spiele", :games, base},
      {"nav-insights", "Erkenntnisse", :insights, base <> "/insights"},
      {"nav-goals", "Ziele", :goals, base <> "/goals"},
      {"nav-lane", "Lane", :lane, base <> "/lane"},
      {"nav-builds", "Builds", :builds, base <> "/builds"},
      {"nav-notes", "Notizen", :notes, base <> "/notes"}
    ]
  end
end
