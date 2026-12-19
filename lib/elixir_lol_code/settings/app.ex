defmodule ElixirLolCode.Settings.App do
  @moduledoc """
  Wirksame App-Einstellungen (siehe `ElixirLolCode.Settings.AppCore`).

  - `default_player`: `%{riot_id: "Name#TAG", platform: "euw1"}` oder `nil` (automatisch)
  - `lockfile_path`: Pfad zur Lockfile des League-Clients
  - `pool_share`: Anteil gezielter Mid/Top-/Pool-Spiele des Meta-Crawlers (0.0–1.0)
  - `tiers`: Ligen des Meta-Crawlers (Riot-Schreibweise)
  - `background_share`: Anteil des Riot-Kontingents für Hintergrund-Anfragen (0.1–0.9)
  - `auto_sync_interval_ms`: Intervall des Auto-Syncs (`nil` = aus)
  - `keep_patches`: behaltene Meta-Patches
  - `post_game_sync`: Sync nach Spielende an/aus
  - `post_game_delay_ms`: Wartezeit nach Spielende bis zum Sync
  """

  defstruct [
    :default_player,
    :lockfile_path,
    :pool_share,
    :tiers,
    :background_share,
    :auto_sync_interval_ms,
    :keep_patches,
    :post_game_sync,
    :post_game_delay_ms
  ]

  @type t :: %__MODULE__{
          default_player: %{riot_id: String.t(), platform: String.t() | nil} | nil,
          lockfile_path: String.t(),
          pool_share: float(),
          tiers: [String.t()],
          background_share: float(),
          auto_sync_interval_ms: pos_integer() | nil,
          keep_patches: pos_integer(),
          post_game_sync: boolean(),
          post_game_delay_ms: non_neg_integer()
        }
end
