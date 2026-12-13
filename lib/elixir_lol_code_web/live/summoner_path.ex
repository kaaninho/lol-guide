defmodule ElixirLolCodeWeb.SummonerPath do
  @moduledoc """
  Übersetzung zwischen Riot-ID ("Name#TAG") und URL-Segment ("Name-TAG").
  Beim Zurückparsen wird am LETZTEN "-" getrennt.
  """

  @doc ~s|"Name#TAG" → {:ok, "Name-TAG"}; ohne "#" → :error.|
  @spec to_slug(String.t()) :: {:ok, String.t()} | :error
  def to_slug(riot_id) when is_binary(riot_id) do
    case split_last(String.trim(riot_id), "#") do
      {name, tag} -> {:ok, "#{String.trim(name)}-#{String.trim(tag)}"}
      nil -> :error
    end
  end

  def to_slug(_), do: :error

  @doc ~s|"Name-TAG" → "Name#TAG"; ohne "-" unverändert (die Shell meldet dann :invalid_riot_id).|
  @spec from_slug(String.t()) :: String.t()
  def from_slug(slug) do
    case split_last(slug, "-") do
      {name, tag} -> "#{name}##{tag}"
      nil -> slug
    end
  end

  defp split_last(string, sep) do
    case String.split(string, sep) do
      [_single] -> nil
      parts -> {parts |> Enum.drop(-1) |> Enum.join(sep), List.last(parts)}
    end
  end
end
