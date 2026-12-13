defmodule ElixirLolCode.Matches.Core do
  @moduledoc """
  Functional Core: rohes match-v5-Match (+ optional Timeline) → PlayerGames.

  VERTRAG (Signaturen nicht ändern). Implementierung: Storage-Agent.
  """

  alias ElixirLolCode.Matches.PlayerGame

  @doc """
  Erzeugt für JEDEN Teilnehmer des Matches ein `PlayerGame` (allies/enemies gefüllt,
  Lane-Gegner = Gegner mit gleicher `teamPosition`; Timeline-Diffs bei Minute 10/15
  aus den Frames mit timestamp 600_000 bzw. 900_000 bzw. dem letzten Frame davor).
  `raw_timeline` darf `nil` sein → Timeline-Felder `nil`.
  """
  @spec to_player_games(raw_match :: map(), raw_timeline :: map() | nil, platform :: String.t()) ::
          {:ok, [PlayerGame.t()]} | {:error, :invalid_match}
  def to_player_games(_raw_match, _raw_timeline, _platform), do: raise("not implemented")

  @doc ~s|"16.24.712.3456" → "16.24"; nil/ungültig → nil.|
  @spec patch(String.t() | nil) :: String.t() | nil
  def patch(_game_version), do: raise("not implemented")
end
