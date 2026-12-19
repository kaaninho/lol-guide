defmodule ElixirLolCode.Meta.Blend.Core do
  @moduledoc """
  Functional Core: mischt eigene Werte mit Meta-Werten (Silber/Gold). Keine IO.

  ## Formel (Bayes-Schrumpfung)

  Winrate: `gemischt = (eigene_siege + k · meta_rate) / (eigene_spiele + k)`.
  Ø-Werte (z. B. Gold-Diff @10): `gemischt = (eigener_Ø · n + k · meta_Ø) / (n + k)`.

  Der Meta-Wert zählt also wie `k` zusätzliche „Spiele“ mit Meta-Ergebnis. Bei `n = k`
  zählen eigene Daten und Meta gleich viel, bei `n = 4k` die eigenen zu 80 %.

  **Warum k = #{20}:** Die Winrate aus `n` Spielen streut um ± 0,5 / √n (Standardfehler),
  bei 20 Spielen also um ± 11 Prozentpunkte. Wie weit die echte Winrate EINES Spielers in
  einem Matchup typischerweise von der Meta abweicht, schätzen wir auf ebenfalls etwa
  ± 10–11 Punkte (Spielstil, Erfahrung auf dem Champion). Die Schrumpfungs-Konstante der
  Beta-Binomial-Schätzung ist `k = p(1−p) / τ² ≈ 0,25 / 0,11² ≈ 20`. Kleiner (z. B. 5)
  würde 3 von 3 Siegen schon als ~ 85 % lesen; größer (z. B. 50) würde selbst 60 eigene
  Spiele noch zur Hälfte überstimmen.

  ## Randfälle

  - Ohne Meta-Wert: eigener Wert unverändert (`own_weight` 1.0).
  - Ohne eigene Spiele: Meta-Wert (`own_weight` 0.0).
  - Ohne beides: `value` `nil`.
  """

  alias ElixirLolCode.Meta.Blended

  @k 20

  @doc "Gewicht `k` der Meta-Werte (in „Spielen“)."
  @spec k() :: pos_integer()
  def k, do: @k

  @doc """
  Mischt eine eigene Bilanz (`own_wins` aus `own_games`) mit einer Meta-Winrate
  (`meta_rate` in Prozent 0..100 oder `nil`, aus `meta_games` Spielen). Alle Raten im
  Ergebnis in Prozent mit einer Nachkommastelle.
  """
  @spec win_rate(
          non_neg_integer(),
          non_neg_integer(),
          float() | nil,
          non_neg_integer(),
          keyword()
        ) ::
          Blended.t()
  def win_rate(own_wins, own_games, meta_rate, meta_games, opts \\ []) do
    k = Keyword.get(opts, :k, @k)
    own = if own_games > 0, do: Float.round(own_wins / own_games * 100, 1)

    value =
      cond do
        is_nil(meta_rate) -> own
        own_games == 0 -> round1(meta_rate)
        true -> Float.round((own_wins * 100 + k * meta_rate) / (own_games + k), 1)
      end

    %Blended{
      value: value,
      own: own,
      own_games: own_games,
      meta: meta_rate && round1(meta_rate),
      meta_games: meta_games,
      own_weight: own_weight(own_games, meta_rate, k)
    }
  end

  @doc """
  Mischt einen eigenen Ø (`own_avg` aus `own_games` Spielen, `nil` ohne) mit einem
  Meta-Ø (`meta_avg` aus `meta_games` Spielen, `nil` ohne). Ergebnis mit einer
  Nachkommastelle.
  """
  @spec mean(number() | nil, non_neg_integer(), number() | nil, non_neg_integer(), keyword()) ::
          Blended.t()
  def mean(own_avg, own_games, meta_avg, meta_games, opts \\ []) do
    k = Keyword.get(opts, :k, @k)
    own_games = if is_nil(own_avg), do: 0, else: own_games

    value =
      cond do
        own_games == 0 and is_nil(meta_avg) -> nil
        is_nil(meta_avg) -> round1(own_avg)
        own_games == 0 -> round1(meta_avg)
        true -> Float.round((own_avg * own_games + k * meta_avg) / (own_games + k), 1)
      end

    %Blended{
      value: value,
      own: own_avg && round1(own_avg),
      own_games: own_games,
      meta: meta_avg && round1(meta_avg),
      meta_games: meta_games,
      own_weight: own_weight(own_games, meta_avg, k)
    }
  end

  defp own_weight(0, _meta, _k), do: 0.0
  defp own_weight(_own_games, nil, _k), do: 1.0
  defp own_weight(own_games, _meta, k), do: Float.round(own_games / (own_games + k), 2)

  defp round1(value), do: Float.round(value * 1.0, 1)
end
