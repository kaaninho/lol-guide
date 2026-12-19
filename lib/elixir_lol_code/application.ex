defmodule ElixirLolCode.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    ElixirLolCode.Settings.preinstall_log_filter()

    children = [
      ElixirLolCodeWeb.Telemetry,
      ElixirLolCode.Repo,
      {Ecto.Migrator,
       repos: Application.fetch_env!(:elixir_lol_code, :ecto_repos), skip: skip_migrations?()},
      # Terminal-Ausgaben: gespeicherte Schalter laden, Logger-Filter installieren
      ElixirLolCode.Settings,
      {DNSCluster, query: Application.get_env(:elixir_lol_code, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: ElixirLolCode.PubSub},
      # Start the Finch HTTP client for sending emails
      {Finch, name: ElixirLolCode.Finch},
      # App-weiter Rate-Limiter für die Riot-API
      ElixirLolCode.RateLimiter,
      # Kurzlebiger Lese-Cache der Meta-Daten (ETS)
      ElixirLolCode.Meta.Cache,
      # Match-Sync: Worker pro Spieler + Auto-Sync-Scheduler
      ElixirLolCode.Sync.Supervisor,
      # Meta-Crawler (nur bei config :meta_crawl, enabled: true)
      ElixirLolCode.MetaCrawl.Supervisor,
      # Start to serve requests, typically the last entry
      ElixirLolCodeWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: ElixirLolCode.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    ElixirLolCodeWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp skip_migrations?() do
    # By default, sqlite migrations are run when using a release
    System.get_env("RELEASE_NAME") != nil
  end
end
