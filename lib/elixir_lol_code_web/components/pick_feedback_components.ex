defmodule ElixirLolCodeWeb.PickFeedbackComponents do
  @moduledoc """
  Anzeige der Rückmeldung „Wie gut ist der Picker?“ (`PickFeedback.Report`) in den
  Erkenntnissen und die Zeile in der Spielauswertung.
  """
  use Phoenix.Component

  import ElixirLolCodeWeb.InsightsComponents, only: [pct: 1, summary_parts: 1]

  alias ElixirLolCode.PickFeedback.{Report, Stat}

  attr :report, Report, required: true

  @doc "Abschnitt „Wie gut ist der Picker?“."
  def report(assigns) do
    ~H"""
    <div id="pick-feedback-body" class="space-y-4 text-sm">
      <p id="pick-feedback-summary" class="text-slate-300">
        <.summary_parts parts={@report.summary} />
      </p>

      <p :if={@report.snapshots == 0} id="pick-feedback-empty" class="text-slate-400">
        Noch keine Mitschriften. Hab während der Champion-Auswahl die Übersicht oder die Seite
        „Champion-Auswahl“ offen – beim Lock merkt sich RiftLedger die Vorschläge.
      </p>

      <div :if={@report.snapshots > 0} class="grid gap-4 lg:grid-cols-2">
        <div>
          <h3 class="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
            Gefolgt oder eigener Pick?
          </h3>
          <table id="pick-feedback-groups" class="w-full">
            <tbody>
              <.stat_row
                :for={g <- @report.groups}
                id={"pick-feedback-#{g.key}"}
                label={g.label}
                stat={g.stat}
              />
            </tbody>
          </table>

          <h3 class="mb-2 mt-4 text-xs font-semibold uppercase tracking-wider text-slate-500">
            Gefolgt – nach Art
          </h3>
          <table id="pick-feedback-kinds" class="w-full">
            <tbody>
              <.stat_row
                :for={k <- @report.by_kind}
                id={"pick-feedback-kind-#{k.kind}"}
                label={k.label}
                stat={k.stat}
              />
            </tbody>
          </table>

          <h3 class="mb-2 mt-4 text-xs font-semibold uppercase tracking-wider text-slate-500">
            Mit/ohne bekannten Lane-Gegner
          </h3>
          <table id="pick-feedback-opponent" class="w-full">
            <tbody :for={o <- @report.by_opponent}>
              <.stat_row
                id={"pick-feedback-opponent-#{o.known?}-followed"}
                label={o.label <> ": gefolgt"}
                stat={o.followed}
              />
              <.stat_row
                id={"pick-feedback-opponent-#{o.known?}-own"}
                label={o.label <> ": eigener Pick"}
                stat={o.own}
              />
            </tbody>
          </table>
        </div>

        <div>
          <h3 class="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
            Kalibrierung: Score vs. echte Winrate
          </h3>
          <table id="pick-feedback-calibration" class="w-full">
            <thead>
              <tr class="text-left text-[11px] uppercase tracking-wider text-slate-500">
                <th class="py-1 font-medium">Score</th>
                <th class="py-1 font-medium">Ø erwartet</th>
                <th class="py-1 font-medium">Echt</th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={b <- @report.calibration}
                id={"pick-feedback-bucket-#{b.key}"}
                class="border-t border-slate-800"
              >
                <td class="py-1.5 text-slate-300">{b.label}</td>
                <td class="py-1.5 text-slate-400">{pct(b.predicted)}</td>
                <td class="py-1.5"><.stat_value stat={b.stat} /></td>
              </tr>
            </tbody>
          </table>
          <p id="pick-feedback-verdict" class="mt-2 text-xs text-slate-400">
            {verdict_text(@report)}
          </p>
          <p :if={@report.bans.total > 0} id="pick-feedback-bans" class="mt-3 text-xs text-slate-400">
            Banns: {@report.bans.recommended} von {@report.bans.total} eigenen Banns waren empfohlen.
          </p>
        </div>
      </div>

      <p class="text-[11px] text-slate-500">
        {@report.snapshots} Champion-Auswahlen mitgeschrieben, {@report.games} davon einem Solo/Duo-Spiel
        zugeordnet (Remakes zählen nicht). Score = Pick-Score beim Lock; „vorsichtig“ = Wilson-Untergrenze.
      </p>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :stat, Stat, required: true

  defp stat_row(assigns) do
    ~H"""
    <tr id={@id} class="border-t border-slate-800">
      <td class="py-1.5 pr-2 text-slate-300">{@label}</td>
      <td class="py-1.5 text-right"><.stat_value stat={@stat} /></td>
    </tr>
    """
  end

  attr :stat, Stat, required: true

  defp stat_value(%{stat: %Stat{enough?: false}} = assigns) do
    ~H"""
    <span class="text-xs text-slate-500" data-enough="false">
      noch zu wenige Spiele ({@stat.games}/{@stat.min_games})
    </span>
    """
  end

  defp stat_value(assigns) do
    ~H"""
    <span data-enough="true" title={"#{@stat.wins} Siege aus #{@stat.games} Spielen"}>
      <span class={rate_class(@stat.win_rate)}>{pct(@stat.win_rate)}</span>
      <span class="text-xs text-slate-500">
        · vorsichtig {pct(@stat.confidence)} · {@stat.games} Spiele
      </span>
    </span>
    """
  end

  defp rate_class(rate) when rate >= 50, do: "font-semibold text-emerald-400"
  defp rate_class(_rate), do: "font-semibold text-rose-400"

  defp verdict_text(%Report{verdict: :too_few, actual: actual}),
    do: "Urteil ab #{actual.min_games} gefolgten Spielen (bisher #{actual.games})."

  defp verdict_text(%Report{verdict: :optimistic} = r),
    do:
      "Scores zu optimistisch: Ø #{pct(r.predicted)} erwartet, aber #{pct(r.actual.win_rate)} gewonnen " <>
        "(95 %-Bereich bis #{pct(r.actual.upper)})."

  defp verdict_text(%Report{verdict: :pessimistic} = r),
    do:
      "Scores eher zu vorsichtig: Ø #{pct(r.predicted)} erwartet, #{pct(r.actual.win_rate)} gewonnen " <>
        "(95 %-Bereich ab #{pct(r.actual.confidence)})."

  defp verdict_text(%Report{verdict: :fair} = r),
    do:
      "Scores passen: Ø #{pct(r.predicted)} erwartet, #{pct(r.actual.win_rate)} gewonnen " <>
        "(im 95 %-Bereich #{pct(r.actual.confidence)}–#{pct(r.actual.upper)})."

  attr :line, :map, required: true, doc: "`PickFeedback.game_line/2`"

  @doc "Zeile „Picker“ in der Spielauswertung."
  def game_line(assigns) do
    ~H"""
    <p
      id="review-pick-feedback"
      data-followed={to_string(@line.followed?)}
      class="mt-3 rounded-lg border border-slate-800 bg-slate-950/40 px-3 py-2 text-sm"
    >
      <span class="text-xs uppercase tracking-wider text-slate-500">Picker:</span>
      <span class={if @line.followed?, do: "text-emerald-300", else: "text-slate-300"}>
        {@line.text}
      </span>
      <span :if={@line.ban} id="review-pick-feedback-ban" class="text-slate-400">· {@line.ban}</span>
    </p>
    """
  end
end
