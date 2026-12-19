defmodule ElixirLolCodeWeb.PostGameComponents do
  @moduledoc """
  Darstellung der Spielauswertung (`ElixirLolCode.PostGame.Review`): Kachel „Letztes Spiel –
  Auswertung“ auf der Übersicht und die Bausteine der Detailseite (`GameReviewLive`).
  Reine Funktionskomponenten; Zahlen formatiert `PostGame.format/3`.
  """
  use ElixirLolCodeWeb, :html

  alias ElixirLolCode.{Dashboard, PostGame}
  alias ElixirLolCode.PostGame.{Comparison, Hint, Review}
  alias ElixirLolCodeWeb.{DashboardComponents, DDragon}

  # Zeilen der Kachel (Rest auf der Detailseite).
  @tile_keys [:gold_diff_10, :cs_diff_10, :gold_diff_15, :cs_diff_15]

  # ---------------------------------------------------------------------------
  # Kachel (Übersicht)
  # ---------------------------------------------------------------------------

  attr :result, :any, required: true, doc: "`{:ok, Review}`, `{:error, _}` oder `nil` (lädt)"
  attr :now, DateTime, required: true
  attr :games_path, :string, required: true, doc: "Pfad `…/summoners/:platform/:riot_id/games`"
  attr :pending?, :boolean, default: false, doc: "Spielende erkannt, Sync angestoßen"

  @doc "Kachel „Letztes Spiel – Auswertung“."
  def review_tile(assigns) do
    ~H"""
    <DashboardComponents.tile id="dashboard-review" title="Letztes Spiel – Auswertung">
      <:actions :if={match?({:ok, _}, @result)}>
        <.link
          id="dashboard-review-link"
          navigate={@games_path <> "/" <> URI.encode(elem(@result, 1).match_id)}
          class="text-emerald-400 hover:text-emerald-300"
        >
          Ganze Auswertung →
        </.link>
      </:actions>

      <p
        :if={@pending?}
        id="dashboard-review-pending"
        class="mb-3 rounded-lg border border-sky-900/60 bg-sky-950/40 px-3 py-2 text-sm text-sky-100"
      >
        Spiel beendet – neue Spiele werden geladen, die Auswertung folgt gleich.
      </p>

      <%= case @result do %>
        <% nil -> %>
          <p class="text-sm text-slate-500">Wird geladen …</p>
        <% {:ok, review} -> %>
          <.head review={review} now={@now} />
          <.status_note review={review} />
          <div class="mt-4 grid gap-4 lg:grid-cols-2">
            <.hint_list review={review} id="dashboard-review-hints" />
            <.comparison_list
              id="dashboard-review-rows"
              comparisons={tile_rows(review.comparisons)}
              compact
            />
          </div>
        <% {:error, :no_games} -> %>
          <p id="dashboard-review-empty" class="text-sm text-slate-500">
            Noch keine gespeicherten Solo/Duo-Spiele – nach dem nächsten Sync erscheint hier die
            Auswertung deines letzten Spiels.
          </p>
        <% _error -> %>
          <p class="text-sm text-slate-500">Konnte nicht geladen werden.</p>
      <% end %>
    </DashboardComponents.tile>
    """
  end

  defp tile_rows(comparisons) do
    preferred = Enum.filter(comparisons, &(&1.key in @tile_keys))
    if preferred == [], do: Enum.take(comparisons, 4), else: preferred
  end

  # ---------------------------------------------------------------------------
  # Bausteine
  # ---------------------------------------------------------------------------

  attr :review, Review, required: true
  attr :now, DateTime, required: true
  attr :large, :boolean, default: false

  @doc "Kopf: Champion gegen Lane-Gegner, Ergebnis, K/D/A, CS, Datum."
  def head(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-3" data-match={@review.match_id}>
      <img
        :if={@review.champion}
        src={DDragon.champion_icon_url(@review.version, @review.champion)}
        alt=""
        class={[if(@large, do: "h-14 w-14", else: "h-10 w-10"), "shrink-0 rounded-lg bg-slate-800"]}
      />
      <div class="min-w-0">
        <p class={["font-semibold text-slate-100", @large && "text-xl"]}>
          <span class={result_class(@review)}>{result_label(@review)}</span>
          mit {@review.champion_name || "?"}
          <span :if={@review.opponent_name} class="text-slate-400">
            vs. {@review.opponent_name}
          </span>
        </p>
        <p class="text-xs text-slate-400">
          {@review.kills}/{@review.deaths}/{@review.assists} · {@review.cs} CS · {duration(
            @review.duration_seconds
          )} · {date(@review.ended_at)} ({Dashboard.ago(@review.ended_at, @now)})
          <span :if={@review.role}>· {role_label(@review.role)}</span>
        </p>
      </div>
      <img
        :if={@review.opponent}
        src={DDragon.champion_icon_url(@review.version, @review.opponent)}
        alt=""
        class={[if(@large, do: "h-14 w-14", else: "h-10 w-10"), "shrink-0 rounded-lg bg-slate-800"]}
      />
    </div>
    """
  end

  attr :review, Review, required: true

  @doc "Hinweis bei Remake, fehlender Timeline oder zu dünnen Daten."
  def status_note(assigns) do
    ~H"""
    <p
      :if={note(@review)}
      id="review-note"
      data-status={@review.status}
      class="mt-3 rounded-lg border border-slate-800 bg-slate-950/60 px-3 py-2 text-sm text-slate-400"
    >
      {note(@review)}
    </p>
    """
  end

  defp note(%Review{status: :remake}), do: "Remake – dieses Spiel wird nicht ausgewertet."
  defp note(%Review{thin?: true}), do: "Zu wenige Vergleichsdaten für eine Auswertung."

  defp note(%Review{status: :no_timeline}),
    do: "Ohne Timeline bzw. Lane-Gegner – keine Werte bei 10/15 Minuten, nur Gesamtwerte."

  defp note(_review), do: nil

  attr :review, Review, required: true
  attr :id, :string, required: true

  @doc "1–3 Hinweise (Verbesserungspunkte zuerst)."
  def hint_list(assigns) do
    ~H"""
    <div id={@id}>
      <p class="mb-2 text-xs uppercase tracking-wide text-slate-500">Hinweise</p>
      <ul :if={@review.hints != []} class="space-y-2">
        <li
          :for={hint <- @review.hints}
          data-kind={hint.kind}
          class={["rounded-lg border px-3 py-2 text-sm", hint_class(hint)]}
        >
          {hint.text}
        </li>
      </ul>
      <p :if={@review.hints == [] and @review.status != :remake} class="text-sm text-slate-500">
        {if @review.thin?,
          do: "Zu wenige Vergleichsdaten – keine Hinweise.",
          else: "Keine auffälligen Abweichungen – alles im Rahmen."}
      </p>
    </div>
    """
  end

  defp hint_class(%Hint{kind: :strength}),
    do: "border-emerald-900/60 bg-emerald-950/30 text-emerald-100"

  defp hint_class(%Hint{kind: :build}), do: "border-sky-900/60 bg-sky-950/30 text-sky-100"
  defp hint_class(_hint), do: "border-amber-900/50 bg-amber-950/30 text-amber-100"

  attr :comparisons, :list, required: true
  attr :id, :string, required: true
  attr :compact, :boolean, default: false

  @doc "Vergleichszeilen: Wert, Vergleichswert, Abweichung, Herkunft."
  def comparison_list(assigns) do
    ~H"""
    <div id={@id}>
      <p class="mb-2 text-xs uppercase tracking-wide text-slate-500">
        Du vs. Vergleich
      </p>
      <p :if={@comparisons == []} class="text-sm text-slate-500">Keine Vergleichswerte.</p>
      <table :if={@comparisons != []} class="w-full text-sm">
        <thead :if={!@compact} class="text-left text-xs text-slate-500">
          <tr>
            <th class="py-1 font-normal">Wert</th>
            <th class="py-1 text-right font-normal">Du</th>
            <th class="py-1 text-right font-normal">Schnitt</th>
            <th class="py-1 text-right font-normal">Abweichung</th>
            <th class="py-1 pl-4 font-normal">Vergleich</th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={c <- @comparisons}
            id={"#{@id}-#{c.key}"}
            data-verdict={c.verdict}
            class="border-t border-slate-800/70"
          >
            <td class="py-1.5 text-slate-300">{c.label}</td>
            <td class={["py-1.5 text-right font-semibold tabular-nums", verdict_class(c.verdict)]}>
              {value_text(c)}
            </td>
            <td class="py-1.5 text-right tabular-nums text-slate-400" title={c.basis.text}>
              {PostGame.format(c.reference, c.decimals, signed: c.signed?)}
            </td>
            <td class={["py-1.5 text-right tabular-nums", verdict_class(c.verdict)]}>
              {delta_text(c)}
            </td>
            <td :if={!@compact} class="py-1.5 pl-4 text-xs text-slate-500">{c.basis.text}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :review, Review, required: true

  @doc "Build-Vergleich (Kern, Keystone) gegen die häufigste Meta-Wahl."
  def build_section(assigns) do
    ~H"""
    <section id="review-build" class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4">
      <h2 class="mb-3 text-sm font-semibold uppercase tracking-wider text-slate-400">
        Build vs. Meta
      </h2>
      <p :if={!@review.build} class="text-sm text-slate-500">
        Kein Build-Vergleich – eigener Build oder Meta-Daten fehlen.
      </p>
      <div :if={@review.build} class="space-y-3 text-sm">
        <.build_entry
          :if={@review.build.core}
          id="review-build-core"
          title="Item-Kern"
          entry={@review.build.core}
          version={@review.version}
          items?
        />
        <.build_entry
          :if={@review.build.keystone}
          id="review-build-keystone"
          title="Keystone"
          entry={@review.build.keystone}
          version={@review.version}
        />
        <p class="text-xs text-slate-500">{@review.build.source}</p>
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :entry, :map, required: true
  attr :version, :string, required: true
  attr :items?, :boolean, default: false

  defp build_entry(assigns) do
    ~H"""
    <div id={@id} data-matches={to_string(@entry.matches?)}>
      <p class="text-xs uppercase tracking-wide text-slate-500">
        {@title}
        <span :if={@entry.matches?} class="ml-1 text-emerald-400">wie die Meta</span>
        <span :if={!@entry.matches?} class="ml-1 text-amber-300">weicht ab</span>
      </p>
      <div class="mt-1 grid gap-1 sm:grid-cols-2">
        <div>
          <p class="text-xs text-slate-500">Du</p>
          <p class="flex flex-wrap items-center gap-1 text-slate-200">
            <.item_icons :if={@items?} ids={@entry.own} version={@version} />
            {@entry.own_label}
          </p>
        </div>
        <div>
          <p class="text-xs text-slate-500">
            Meta{if @entry.vs_opponent?, do: " (gegen diesen Gegner)"} · {meta_stats(@entry)}
          </p>
          <p class="flex flex-wrap items-center gap-1 text-slate-200">
            <.item_icons :if={@items?} ids={@entry.meta} version={@version} />
            {@entry.meta_label}
          </p>
        </div>
      </div>
    </div>
    """
  end

  attr :ids, :list, required: true
  attr :version, :string, required: true

  defp item_icons(assigns) do
    ~H"""
    <img
      :for={id <- @ids}
      src={DDragon.item_icon_url(@version, id)}
      alt=""
      class="h-6 w-6 rounded bg-slate-800"
    />
    """
  end

  defp meta_stats(%{win_rate: rate, games: games}) when is_number(rate),
    do: "#{PostGame.format(rate)} % Winrate · #{PostGame.format(games)} Spiele"

  defp meta_stats(%{games: games}), do: "#{PostGame.format(games)} Spiele"

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  defp value_text(%Comparison{value: value} = c),
    do: PostGame.format(value, if(is_float(value), do: c.decimals, else: 0), signed: c.signed?)

  defp delta_text(%Comparison{} = c), do: PostGame.format(c.delta, c.decimals, signed: true)

  defp verdict_class(:good), do: "text-emerald-400"
  defp verdict_class(:bad), do: "text-rose-400"
  defp verdict_class(_), do: "text-slate-200"

  defp result_label(%Review{remake: true}), do: "Remake"
  defp result_label(%Review{win: true}), do: "Sieg"
  defp result_label(_review), do: "Niederlage"

  defp result_class(%Review{remake: true}), do: "text-slate-300"
  defp result_class(%Review{win: true}), do: "text-emerald-400"
  defp result_class(_review), do: "text-rose-400"

  defp role_label("TOP"), do: "Top"
  defp role_label("JUNGLE"), do: "Jungle"
  defp role_label("MIDDLE"), do: "Mid"
  defp role_label("BOTTOM"), do: "Bot"
  defp role_label("UTILITY"), do: "Support"
  defp role_label(role), do: role

  defp duration(nil), do: "–"

  defp duration(seconds),
    do:
      "#{div(seconds, 60)}:#{seconds |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"

  defp date(nil), do: "–"
  defp date(%DateTime{} = at), do: Calendar.strftime(at, "%d.%m. %H:%M")
end
