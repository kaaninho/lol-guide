defmodule ElixirLolCode.Notes.Core do
  @moduledoc """
  Functional Core der persönlichen Matchup-Notizen (rein, ohne IO).

  - `build/4` – Formular-Eingabe prüfen und in eine `Note` übersetzen
  - `for_matchup/3` – passende Notizen für eine Situation, sortiert: exaktes Matchup >
    gegen den Gegner allgemein > eigener Champion allgemein
  - `sort/1`, `filter/2`, `find/3`, `matchup_index/1`, `champions/1` – Liste/Seite
  - `kind/1`, `title/2` – Art und lesbare Überschrift einer Notiz
  - `edit_key/2` – welche Notiz „Notiz bearbeiten“ an einer Matchup-Stelle meint
  - `quick_picks/2` – meistgespielte eigene Champions und häufigste Lane-Gegner

  Champions sind Data-Dragon-IDs (`"MonkeyKing"`), Anzeigenamen kommen als `names`-Map rein.
  """

  alias ElixirLolCode.Champions.Core, as: ChampionsCore
  alias ElixirLolCode.Matches.PlayerGame
  alias ElixirLolCode.Notes.Note

  @max_length 2_000

  @type kind :: :matchup | :opponent | :champion
  @type error :: :empty_text | :too_long | :no_champion | :unknown_champion | :invalid_puuid

  @doc "Höchstlänge des Textes (Zeichen)."
  @spec max_length() :: pos_integer()
  def max_length, do: @max_length

  @doc """
  Prüft eine Eingabe (`%{"champion" => …, "opponent" => …, "text" => …}`, String- oder
  Atom-Schlüssel) und baut die zu speichernde Notiz mit `updated_at = now`.

  Leere Champion-Felder werden `nil`; mindestens einer muss gesetzt sein. Text wird an den
  Rändern gekürzt (Zeilenumbrüche innen bleiben, `\\r\\n` → `\\n`) und darf nicht leer oder
  länger als #{@max_length} Zeichen sein. Ist `names` nicht leer, müssen beide Champions darin
  vorkommen (ohne Data-Dragon-Daten keine Prüfung).
  """
  @spec build(map(), String.t(), DateTime.t(), ChampionsCore.names()) ::
          {:ok, Note.t()} | {:error, error()}
  def build(attrs, puuid, %DateTime{} = now, names) when is_map(attrs) and is_map(names) do
    champion = ChampionsCore.canonical_id(names, champion_param(attrs, :champion))
    opponent = ChampionsCore.canonical_id(names, champion_param(attrs, :opponent))
    text = text_param(attrs)

    cond do
      not (is_binary(puuid) and puuid != "") ->
        {:error, :invalid_puuid}

      is_nil(champion) and is_nil(opponent) ->
        {:error, :no_champion}

      not known?(names, champion) or not known?(names, opponent) ->
        {:error, :unknown_champion}

      text == "" ->
        {:error, :empty_text}

      String.length(text) > @max_length ->
        {:error, :too_long}

      true ->
        {:ok,
         %Note{puuid: puuid, champion: champion, opponent: opponent, text: text, updated_at: now}}
    end
  end

  defp champion_param(attrs, key) do
    case Map.get(attrs, Atom.to_string(key), Map.get(attrs, key)) do
      value when is_binary(value) ->
        case String.trim(value) do
          "" -> nil
          id -> id
        end

      _ ->
        nil
    end
  end

  defp text_param(attrs) do
    case Map.get(attrs, "text", Map.get(attrs, :text)) do
      value when is_binary(value) -> value |> String.replace("\r\n", "\n") |> String.trim()
      _ -> ""
    end
  end

  defp known?(_names, nil), do: true
  defp known?(names, _id) when map_size(names) == 0, do: true
  defp known?(names, id), do: Map.has_key?(names, id)

  @doc "Art der Notiz: Matchup, gegen einen Champion allgemein oder eigener Champion allgemein."
  @spec kind(Note.t()) :: kind()
  def kind(%Note{champion: c, opponent: o}) when is_binary(c) and is_binary(o), do: :matchup
  def kind(%Note{opponent: o}) when is_binary(o), do: :opponent
  def kind(%Note{}), do: :champion

  @doc """
  Notizen für eigenen Champion `champion` gegen `opponent` (beide dürfen `nil` sein), in
  dieser Reihenfolge: exaktes Matchup, gegen `opponent` allgemein, `champion` allgemein.
  Ohne bekannten Gegner nur die Notiz zum eigenen Champion; ohne eigenen Champion nur die
  allgemeine Notiz zum Gegner.
  """
  @spec for_matchup([Note.t()], String.t() | nil, String.t() | nil) :: [Note.t()]
  def for_matchup(notes, champion, opponent) do
    champion = blank(champion)
    opponent = blank(opponent)

    [
      champion && opponent && find(notes, champion, opponent),
      opponent && find(notes, nil, opponent),
      champion && find(notes, champion, nil)
    ]
    |> Enum.filter(&match?(%Note{}, &1))
  end

  @doc "Die Notiz mit genau diesem Schlüssel oder `nil`."
  @spec find([Note.t()], String.t() | nil, String.t() | nil) :: Note.t() | nil
  def find(notes, champion, opponent) do
    champion = blank(champion)
    opponent = blank(opponent)
    Enum.find(notes, &(same?(&1.champion, champion) and same?(&1.opponent, opponent)))
  end

  defp same?(nil, nil), do: true
  defp same?(a, b), do: ChampionsCore.same?(a, b)

  defp blank(""), do: nil
  defp blank(value), do: value

  @doc "Zuletzt geänderte zuerst (bei Gleichstand nach `id`)."
  @spec sort([Note.t()]) :: [Note.t()]
  def sort(notes) do
    Enum.sort_by(notes, &{-unix(&1.updated_at), -(&1.id || 0)})
  end

  defp unix(%DateTime{} = dt), do: DateTime.to_unix(dt, :microsecond)
  defp unix(_), do: 0

  @doc "Nur Notizen, in denen `champion` als eigener Champion oder Gegner vorkommt (`nil`/`\"\"` = alle)."
  @spec filter([Note.t()], String.t() | nil) :: [Note.t()]
  def filter(notes, champion) when champion in [nil, ""], do: notes

  def filter(notes, champion),
    do: Enum.filter(notes, &(same?(&1.champion, champion) or same?(&1.opponent, champion)))

  @doc "Alle in Notizen vorkommenden Champions (eigene und Gegner), eindeutig und sortiert."
  @spec champions([Note.t()]) :: [String.t()]
  def champions(notes) do
    notes
    |> Enum.flat_map(&[&1.champion, &1.opponent])
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  `%{{champion, opponent} => text}` aller Matchup-Notizen (für Tabellen-Zeilen), Schlüssel als
  kanonische IDs (`Champions.Core.canonical_id/1`).
  """
  @spec matchup_index([Note.t()]) :: %{{String.t(), String.t()} => String.t()}
  def matchup_index(notes) do
    for %Note{} = note <- notes, kind(note) == :matchup, into: %{} do
      {{ChampionsCore.canonical_id(note.champion), ChampionsCore.canonical_id(note.opponent)},
       note.text}
    end
  end

  @doc """
  Überschrift auf Deutsch: „Yasuo vs. Veigar“, „Gegen Veigar (allgemein)“ bzw.
  „Yasuo (allgemein)“.
  """
  @spec title(Note.t(), ChampionsCore.names()) :: String.t()
  def title(%Note{} = note, names) do
    case kind(note) do
      :matchup -> "#{name(names, note.champion)} vs. #{name(names, note.opponent)}"
      :opponent -> "Gegen #{name(names, note.opponent)} (allgemein)"
      :champion -> "#{name(names, note.champion)} (allgemein)"
    end
  end

  @doc """
  Schlüssel `{champion, opponent}` der Notiz, die an einer Matchup-Stelle bearbeitet wird:
  das exakte Matchup, ohne Gegner die Notiz zum eigenen Champion, ohne eigenen Champion die
  zum Gegner; ohne beide `nil`.
  """
  @spec edit_key(String.t() | nil, String.t() | nil) ::
          {String.t() | nil, String.t() | nil} | nil
  def edit_key(champion, opponent) do
    case {blank(champion), blank(opponent)} do
      {nil, nil} -> nil
      key -> key
    end
  end

  @doc """
  Schnellauswahl für das Formular: die `limit` meistgespielten eigenen Champions und die
  `limit` häufigsten Lane-Gegner (ohne Remakes; bei Gleichstand alphabetisch).
  """
  @spec quick_picks([PlayerGame.t()], pos_integer()) :: %{
          champions: [String.t()],
          opponents: [String.t()]
        }
  def quick_picks(games, limit \\ 8) do
    games = Enum.reject(games, & &1.remake)

    %{
      champions: top(games, & &1.champion_name, limit),
      opponents: top(games, & &1.opponent_champion_name, limit)
    }
  end

  defp top(games, fun, limit) do
    games
    |> Enum.map(&(&1 |> fun.() |> ChampionsCore.canonical_id()))
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.frequencies()
    |> Enum.sort_by(fn {id, n} -> {-n, id} end)
    |> Enum.take(limit)
    |> Enum.map(&elem(&1, 0))
  end

  @doc """
  Beim Bearbeiten der Notiz `replaces` (ID oder `nil`) entstand `saved`: ID der alten Notiz,
  die jetzt überflüssig ist (Champions geändert), sonst `nil`.
  """
  @spec obsolete_id(integer() | nil, Note.t()) :: integer() | nil
  def obsolete_id(replaces, %Note{id: id}) when is_integer(replaces) and replaces != id,
    do: replaces

  def obsolete_id(_replaces, _saved), do: nil

  @doc """
  Matchup `{champion, opponent}` im Live-Spiel aus zwei Quellen: Live-Client auf diesem PC
  (`live`, kann ein anderer Spieler sein) und Spectator-Spiel des angesehenen Spielers
  (`spectator`, Gegner per Heuristik). Mit Spectator-Champion zählt dieser; der Gegner des
  Live-Clients (Rolle laut Client, genauer) nur, wenn dort derselbe Champion spielt.
  Ohne Spectator-Daten gilt der Live-Client.
  """
  @spec live_matchup(matchup | nil, matchup | nil) :: matchup
        when matchup: {String.t() | nil, String.t() | nil}
  def live_matchup(live, spectator) do
    {live_champion, live_opponent} = live || {nil, nil}

    case spectator || {nil, nil} do
      {nil, _} ->
        {live_champion, live_opponent}

      {champion, _opponent} when champion == live_champion and is_binary(live_opponent) ->
        {champion, live_opponent}

      {champion, opponent} ->
        {champion, opponent}
    end
  end

  defp name(names, id), do: ChampionsCore.display_name(names, id)
end
