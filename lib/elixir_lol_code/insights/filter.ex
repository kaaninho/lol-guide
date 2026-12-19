defmodule ElixirLolCode.Insights.Filter do
  @moduledoc """
  Functional Core: globale Filter der Erkenntnis-Seite. Nur reine Funktionen.

  - `champion`: eigener Champion (ID wie `PlayerGame.champion_name`) oder `nil` = alle
  - `role`: `team_position` (`"TOP"`, `"JUNGLE"`, `"MIDDLE"`, `"BOTTOM"`, `"UTILITY"`) oder `nil`
  - `period`: `:all`, `:last_30_days` oder `:current_patch` (jüngster Patch der Historie)
  - `min_games`: Zeilen mit weniger Spielen werden in Tabellen ausgeblendet (1, 3, 5, 10)
  - `search`: Textsuche in den Zeilen-Labels (Champion-Namen), ohne Groß-/Kleinschreibung

  `champion`, `role` und `period` filtern die Spiele VOR der Auswertung (`filter_games/3`);
  `min_games` und `search` wirken nur auf die fertigen Zeilen (`visible_rows/3`).
  """

  alias ElixirLolCode.Insights.Row
  alias ElixirLolCode.Matches.PlayerGame

  @roles ~w(TOP JUNGLE MIDDLE BOTTOM UTILITY)
  @periods %{"all" => :all, "30d" => :last_30_days, "patch" => :current_patch}
  @min_games_options [1, 3, 5, 10]
  @default_min_games 3
  @max_text 40

  defstruct champion: nil, role: nil, period: :all, min_games: @default_min_games, search: ""

  @type period :: :all | :last_30_days | :current_patch
  @type t :: %__MODULE__{
          champion: String.t() | nil,
          role: String.t() | nil,
          period: period(),
          min_games: pos_integer(),
          search: String.t()
        }

  @doc "Erlaubte Werte für die Mindestanzahl Spiele."
  @spec min_games_options() :: [pos_integer()]
  def min_games_options, do: @min_games_options

  @doc """
  URL-Query (String-Keys) → Filter. Unbekannte oder ungültige Werte fallen auf den Default zurück.
  Keys: `champion`, `role`, `period` (`all` | `30d` | `patch`), `min`, `q`.
  """
  @spec from_params(map()) :: t()
  def from_params(params) when is_map(params) do
    %__MODULE__{
      champion: text(params["champion"]),
      role: if(params["role"] in @roles, do: params["role"]),
      period: Map.get(@periods, params["period"], :all),
      min_games: min_games(params["min"]),
      search: text(params["q"]) || ""
    }
  end

  @doc "Filter → URL-Query (nur Abweichungen vom Default, String-Keys)."
  @spec to_params(t()) :: %{optional(String.t()) => String.t()}
  def to_params(%__MODULE__{} = filter) do
    period = Enum.find_value(@periods, fn {param, value} -> value == filter.period && param end)

    [
      {"champion", filter.champion},
      {"role", filter.role},
      {"period", if(filter.period != :all, do: period)},
      {"min",
       if(filter.min_games != @default_min_games, do: Integer.to_string(filter.min_games))},
      {"q", if(filter.search != "", do: filter.search)}
    ]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  @doc "Der Teil des Filters, der die Spiele (und damit die Auswertung) verändert – als Cache-Schlüssel."
  @spec games_key(t()) :: {String.t() | nil, String.t() | nil, period()}
  def games_key(%__MODULE__{} = filter), do: {filter.champion, filter.role, filter.period}

  @doc """
  Filtert Spiele nach Champion, Rolle und Zeitraum. `now` ist die aktuelle Zeit (für „letzte 30 Tage“).
  Spiele ohne `started_at` fallen bei „letzte 30 Tage“ heraus, ohne `patch` bei „aktueller Patch“.
  """
  @spec filter_games([PlayerGame.t()], t(), DateTime.t()) :: [PlayerGame.t()]
  def filter_games(games, %__MODULE__{} = filter, %DateTime{} = now) do
    period_filter = period_filter(filter.period, games, now)

    Enum.filter(games, fn game ->
      (filter.champion == nil or game.champion_name == filter.champion) and
        (filter.role == nil or game.team_position == filter.role) and
        period_filter.(game)
    end)
  end

  defp period_filter(:all, _games, _now), do: fn _game -> true end

  defp period_filter(:last_30_days, _games, now) do
    since = DateTime.add(now, -30 * 86_400, :second)

    fn
      %{started_at: %DateTime{} = started_at} -> DateTime.compare(started_at, since) != :lt
      _game -> false
    end
  end

  defp period_filter(:current_patch, games, _now) do
    case current_patch(games) do
      nil -> fn _game -> false end
      patch -> fn game -> game.patch == patch end
    end
  end

  @doc "Jüngster Patch (numerisch verglichen, \"16.10\" > \"16.9\") oder `nil`."
  @spec current_patch([PlayerGame.t()]) :: String.t() | nil
  def current_patch(games) do
    games
    |> Enum.map(& &1.patch)
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.uniq()
    |> Enum.max_by(&patch_sort_key/1, fn -> nil end)
  end

  defp patch_sort_key(patch) do
    patch
    |> String.split(".")
    |> Enum.map(fn part ->
      case Integer.parse(part) do
        {int, _rest} -> int
        :error -> 0
      end
    end)
  end

  @doc "Eigene Champions (IDs) der Spiele, eindeutig und alphabetisch – für die Auswahl."
  @spec own_champions([PlayerGame.t()]) :: [String.t()]
  def own_champions(games) do
    games
    |> Enum.map(& &1.champion_name)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  Sichtbare Zeilen einer Tabelle → `{rows, hidden}`; `hidden` = Anzahl der Zeilen, die wegen
  `min_games` ausgeblendet wurden (Treffer der Suche mitgezählt, sonst nicht).

  Optionen:
  - `search` (Default `true`): Textsuche auf das Label anwenden
  - `min_games` (Default `true`): Mindestanzahl Spiele anwenden
  - `keep` (Default `[]`): Keys, die immer sichtbar bleiben (z. B. `:all`)
  """
  @spec visible_rows([Row.t()], t(), keyword()) :: {[Row.t()], non_neg_integer()}
  def visible_rows(rows, %__MODULE__{} = filter, opts \\ []) do
    keep = Keyword.get(opts, :keep, [])
    needle = String.downcase(filter.search)

    matching =
      if Keyword.get(opts, :search, true) and needle != "" do
        Enum.filter(
          rows,
          &(&1.key in keep or String.contains?(String.downcase(&1.label), needle))
        )
      else
        rows
      end

    {visible, hidden} =
      if Keyword.get(opts, :min_games, true) do
        Enum.split_with(matching, &(&1.key in keep or &1.games >= filter.min_games))
      else
        {matching, []}
      end

    {visible, length(hidden)}
  end

  defp min_games(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} when int in @min_games_options -> int
      _ -> @default_min_games
    end
  end

  defp min_games(_value), do: @default_min_games

  defp text(value) when is_binary(value) do
    case value |> String.trim() |> String.slice(0, @max_text) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp text(_value), do: nil
end
