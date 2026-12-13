defmodule ElixirLolCode.Repo do
  use Ecto.Repo,
    otp_app: :elixir_lol_code,
    adapter: Ecto.Adapters.SQLite3
end
