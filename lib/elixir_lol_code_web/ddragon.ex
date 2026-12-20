defmodule ElixirLolCodeWeb.DDragon do
  @moduledoc """
  URL-Bau für Data-Dragon-Bilder. Reine Funktionen; die Version wird übergeben.
  """

  @base "https://ddragon.leagueoflegends.com"
  @fallback_version "15.24.1"

  @doc "Konfigurierte Standard-Version (Fallback #{@fallback_version})."
  @spec default_version() :: String.t()
  def default_version,
    do: Application.get_env(:elixir_lol_code, :ddragon_version, @fallback_version)

  @doc """
  Leitet die DDragon-Version aus einer `gameVersion` ab ("14.3.567.1234" → "14.3.1").
  Liefert `fallback`, wenn das nicht möglich ist.
  """
  @spec version_from_game_version(String.t() | nil, String.t()) :: String.t()
  def version_from_game_version(game_version, fallback \\ @fallback_version)

  def version_from_game_version(game_version, fallback) when is_binary(game_version) do
    case String.split(game_version, ".") do
      [major, minor | _] ->
        if digits?(major) and digits?(minor), do: "#{major}.#{minor}.1", else: fallback

      _ ->
        fallback
    end
  end

  def version_from_game_version(_game_version, fallback), do: fallback

  @spec profile_icon_url(String.t(), integer() | nil) :: String.t() | nil
  def profile_icon_url(_version, nil), do: nil
  def profile_icon_url(version, id), do: "#{@base}/cdn/#{version}/img/profileicon/#{id}.png"

  @doc """
  Champion-Icon. Riot-Schreibweisen werden auf die Data-Dragon-ID gebracht
  („FiddleSticks“ → „Fiddlesticks“, siehe `Champions.canonical_id/1`) – die Bild-URLs
  unterscheiden Groß-/Kleinschreibung.
  """
  @spec champion_icon_url(String.t(), String.t() | nil) :: String.t() | nil
  def champion_icon_url(_version, nil), do: nil

  def champion_icon_url(version, name),
    do: "#{@base}/cdn/#{version}/img/champion/#{ElixirLolCode.Champions.canonical_id(name)}.png"

  @spec item_icon_url(String.t(), non_neg_integer() | nil) :: String.t() | nil
  def item_icon_url(_version, id) when id in [nil, 0], do: nil
  def item_icon_url(version, id), do: "#{@base}/cdn/#{version}/img/item/#{id}.png"

  defp digits?(s), do: s != "" and String.match?(s, ~r/^\d+$/)
end
