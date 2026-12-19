defmodule ElixirLolCode.Adapters.GoalsStoreEcto.GoalRow do
  @moduledoc false
  # Adapter-Detail: ein Trainingsziel (Tabelle `goals`).
  use Ecto.Schema

  @timestamps_opts [type: :utc_datetime_usec]

  schema "goals" do
    field :puuid, :string
    field :kind, :string
    field :target, :float
    field :champion_name, :string
    field :role, :string
    field :archived, :boolean, default: false
    field :retroactive, :boolean, default: false
    field :created_at, :utc_datetime_usec

    timestamps()
  end
end
