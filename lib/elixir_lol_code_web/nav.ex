defmodule ElixirLolCodeWeb.Nav do
  @moduledoc """
  Zustand der Navigationsleiste (rein): aktiver Bereich und der Spieler, auf den die
  Spieler-Links (Live, Spiele, Erkenntnisse, Ziele, Lane, Builds, Notizen) zeigen.

  Auf einer `/summoners/:platform/:riot_id…`-Seite ist das der angesehene Spieler,
  sonst der Standardspieler (`ElixirLolCode.Dashboard.default_player/0`); ohne beide `nil`.
  """

  alias ElixirLolCode.Matches.TrackedPlayer

  @type section ::
          :overview
          | :search
          | :live
          | :games
          | :insights
          | :goals
          | :lane
          | :builds
          | :notes
          | :meta
          | :settings
  @type player :: %{platform: String.t(), slug: String.t()}
  @type t :: %{active: section() | nil, player: player() | nil, viewing?: boolean()}

  @player_sections %{
    [] => :games,
    ["live"] => :live,
    ["champ-select"] => :live,
    ["insights"] => :insights,
    ["goals"] => :goals,
    ["lane"] => :lane,
    ["builds"] => :builds,
    ["notes"] => :notes
  }

  @doc "Nav-Zustand für einen URL-Pfad (`nil` = noch unbekannt) und den Standardspieler."
  @spec build(String.t() | nil, player() | nil) :: t()
  def build(path, default_player) do
    {active, viewed} = parse(path)
    %{active: active, player: viewed || default_player, viewing?: viewed != nil}
  end

  @doc "Spieler-Ziel aus einem getrackten Spieler (`nil` bleibt `nil`)."
  @spec player(TrackedPlayer.t() | nil) :: player() | nil
  def player(nil), do: nil

  def player(%TrackedPlayer{platform: platform, game_name: name, tag_line: tag}),
    do: %{platform: platform, slug: "#{name}-#{tag}"}

  defp parse(nil), do: {nil, nil}

  defp parse(path) do
    case path |> String.split("/", trim: true) |> Enum.map(&URI.decode/1) do
      [] ->
        {:overview, nil}

      ["search"] ->
        {:search, nil}

      ["meta" | _] ->
        {:meta, nil}

      ["settings" | _] ->
        {:settings, nil}

      ["summoners", platform, slug | rest] ->
        {section(rest), %{platform: platform, slug: slug}}

      _ ->
        {nil, nil}
    end
  end

  # Spielauswertung (`…/games/:match_id`) gehört zu „Spiele“.
  defp section(["games" | _]), do: :games
  defp section(rest), do: @player_sections[rest]
end
