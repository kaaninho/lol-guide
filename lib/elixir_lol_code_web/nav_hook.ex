defmodule ElixirLolCodeWeb.NavHook do
  @moduledoc """
  `on_mount`-Hook aller LiveViews (über `use ElixirLolCodeWeb, :live_view`):
  setzt `@nav` (siehe `ElixirLolCodeWeb.Nav`) bei jedem `handle_params` aus dem
  aktuellen Pfad und behandelt das Suchfeld der Leiste (`"nav-search"`).
  """
  use ElixirLolCodeWeb, :verified_routes

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, push_navigate: 2, put_flash: 3]

  alias ElixirLolCode.Dashboard
  alias ElixirLolCodeWeb.{Nav, SummonerPath}

  def on_mount(:default, _params, _session, socket) do
    default = Nav.player(Dashboard.default_player())

    {:cont,
     socket
     |> assign(:nav, Nav.build(nil, default))
     |> attach_hook(:nav, :handle_params, fn _params, uri, socket ->
       {:cont, assign(socket, :nav, Nav.build(URI.parse(uri).path, default))}
     end)
     |> attach_hook(:nav_search, :handle_event, &handle_event/3)}
  end

  defp handle_event("nav-search", %{"riot_id" => riot_id, "platform" => platform}, socket) do
    case SummonerPath.to_slug(riot_id) do
      {:ok, slug} ->
        {:halt, push_navigate(socket, to: ~p"/summoners/#{platform}/#{slug}")}

      :error ->
        {:halt, put_flash(socket, :error, "Bitte eine Riot-ID wie Name#TAG eingeben.")}
    end
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}
end
