defmodule ElixirLolCode.MetaCrawl.Supervisor do
  @moduledoc """
  Prozessbaum des Meta-Crawlers: startet `MetaCrawl.Runner` nur bei
  `config :elixir_lol_code, :meta_crawl, enabled: true` (im Test aus).
  """
  use Supervisor

  def start_link(opts \\ []), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    enabled =
      Keyword.get_lazy(opts, :enabled, fn ->
        :elixir_lol_code |> Application.get_env(:meta_crawl, []) |> Keyword.get(:enabled, false)
      end)

    children = if enabled, do: [{ElixirLolCode.MetaCrawl.Runner, []}], else: []
    Supervisor.init(children, strategy: :one_for_one)
  end
end
