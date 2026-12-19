defmodule ElixirLolCodeWeb.Router do
  use ElixirLolCodeWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ElixirLolCodeWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", ElixirLolCodeWeb do
    pipe_through :browser

    live "/", DashboardLive
    live "/search", SearchLive
    live "/summoners/:platform/:riot_id", ProfileLive
    live "/summoners/:platform/:riot_id/insights", InsightsLive
    live "/summoners/:platform/:riot_id/goals", GoalsLive
    live "/summoners/:platform/:riot_id/lane", LaneLive
    live "/summoners/:platform/:riot_id/live", LiveGameLive
    live "/summoners/:platform/:riot_id/champ-select", ChampSelectLive
    live "/summoners/:platform/:riot_id/live/screen", LiveScreenLive
    live "/summoners/:platform/:riot_id/builds", BuildsLive
    live "/summoners/:platform/:riot_id/notes", NotesLive
    live "/summoners/:platform/:riot_id/games/:match_id", GameReviewLive
    live "/meta", MetaLive, :index
    live "/meta/:champion", MetaLive, :champion
    live "/settings", SettingsLive
  end

  # Other scopes may use custom stacks.
  # scope "/api", ElixirLolCodeWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:elixir_lol_code, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: ElixirLolCodeWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
