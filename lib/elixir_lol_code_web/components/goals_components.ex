defmodule ElixirLolCodeWeb.GoalsComponents do
  @moduledoc """
  Bausteine der Trainingsziele: Formular, Fortschrittskarte (✓/✗-Leiste, Quote, Serie,
  Verlauf), Abschnitt „Deine Ziele“ der Spielauswertung und die Übersicht-Kachel.
  Texte und Werte kommen aus `ElixirLolCode.Goals` (Shell) – keine Logik hier.
  """
  use ElixirLolCodeWeb, :html

  alias ElixirLolCode.Goals
  alias ElixirLolCodeWeb.DashboardComponents

  # ---------------------------------------------------------------------------
  # Formular
  # ---------------------------------------------------------------------------

  attr :id, :string, required: true
  attr :params, :map, required: true
  attr :errors, :map, default: %{}
  attr :champions, :list, required: true
  attr :submit, :string, required: true
  attr :change, :string, default: nil
  attr :kind_fixed, :atom, default: nil, doc: "beim Bearbeiten: Zieltyp nicht änderbar"
  attr :submit_label, :string, default: "Ziel anlegen"
  slot :actions

  def goal_form(assigns) do
    kind = assigns.kind_fixed || Goals.parse_kind(assigns.params["kind"])
    assigns = assign(assigns, :spec, kind && Goals.kind(kind))

    ~H"""
    <form id={@id} phx-submit={@submit} phx-change={@change} class="space-y-3">
      <div class="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <label :if={is_nil(@kind_fixed)} class="block text-xs text-slate-400">
          Zieltyp
          <select name="kind" class={[field_class(), "mt-1 w-full"]}>
            <option value="">Bitte wählen …</option>
            <option
              :for={spec <- Goals.kinds()}
              value={spec.kind}
              selected={@params["kind"] == Atom.to_string(spec.kind)}
            >
              {kind_option(spec)}
            </option>
          </select>
          <.field_error message={@errors[:kind]} />
        </label>

        <label class="block text-xs text-slate-400">
          {target_label(@spec)}
          <input
            type="text"
            inputmode="decimal"
            name="target"
            value={@params["target"]}
            placeholder={@spec && to_string(@spec.default)}
            class={[field_class(), "mt-1 w-full"]}
          />
          <.field_error message={@errors[:target]} />
        </label>

        <label class="block text-xs text-slate-400">
          Champion
          <select name="champion_name" class={[field_class(), "mt-1 w-full"]}>
            <option value="">Alle Champions</option>
            <option
              :for={{id, name} <- @champions}
              value={id}
              selected={@params["champion_name"] == id}
            >
              {name}
            </option>
          </select>
        </label>

        <label class="block text-xs text-slate-400">
          Rolle
          <select name="role" class={[field_class(), "mt-1 w-full"]}>
            <option value="">Alle Rollen</option>
            <option
              :for={{role, label} <- Goals.roles()}
              value={role}
              selected={@params["role"] == role}
            >
              {label}
            </option>
          </select>
          <.field_error message={@errors[:role]} />
        </label>
      </div>

      <p :if={@spec} class="text-xs text-slate-500">
        Datenquelle: {@spec.data}. Spiele ohne diese Daten zählen als „nicht messbar“.
      </p>

      <div class="flex flex-wrap items-center gap-3">
        <label class="flex items-center gap-2 text-sm text-slate-300">
          <input type="hidden" name="retroactive" value="false" />
          <input
            type="checkbox"
            name="retroactive"
            value="true"
            checked={@params["retroactive"] in ["true", true]}
            class="rounded border-slate-600 bg-slate-950 text-emerald-500"
          /> Rückwirkend anzeigen (letzte 20 Spiele als Ausgangswert)
        </label>
        <div class="ml-auto flex gap-2">
          {render_slot(@actions)}
          <button
            type="submit"
            class="rounded-lg bg-emerald-500 px-3 py-1.5 text-sm font-semibold text-slate-950 hover:bg-emerald-400"
          >
            {@submit_label}
          </button>
        </div>
      </div>
    </form>
    """
  end

  attr :message, :string, default: nil

  defp field_error(assigns) do
    ~H"""
    <span :if={@message} class="mt-1 block text-xs text-rose-400">{@message}</span>
    """
  end

  defp field_class,
    do:
      "rounded-lg border border-slate-700 bg-slate-950 px-3 py-1.5 text-sm text-slate-100 placeholder-slate-500 focus:border-emerald-500 focus:ring-emerald-500"

  defp kind_option(%{op: :no_death_before, label: label}), do: label <> " X"
  defp kind_option(%{op: :gte, label: label, unit: unit}), do: "#{label} ≥ X#{unit}"
  defp kind_option(%{op: :lte, label: label, unit: unit}), do: "#{label} ≤ X#{unit}"

  defp target_label(nil), do: "Zielwert"
  defp target_label(%{op: :no_death_before}), do: "Minute (1–15)"
  defp target_label(%{op: :gte, unit: unit}), do: "Mindestens#{unit_suffix(unit)}"
  defp target_label(%{op: :lte, unit: unit}), do: "Höchstens#{unit_suffix(unit)}"

  defp unit_suffix(""), do: ""
  defp unit_suffix(unit), do: " (in#{unit})"

  # ---------------------------------------------------------------------------
  # Fortschritt
  # ---------------------------------------------------------------------------

  attr :progress, :map, required: true
  attr :names, :map, default: %{}
  slot :actions
  slot :inner_block

  def progress_card(assigns) do
    assigns =
      assign(assigns,
        goal: assigns.progress.goal,
        restriction: Goals.restriction(assigns.progress.goal, assigns.names)
      )

    ~H"""
    <article
      id={"goal-#{@goal.id}"}
      class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4"
    >
      <div class="flex flex-wrap items-start justify-between gap-3">
        <div>
          <h3 class="text-base font-semibold text-slate-100">{Goals.describe(@goal)}</h3>
          <p class="text-xs text-slate-400">
            {@restriction || "Alle Champions und Rollen"} · seit {date(@goal.created_at)}
            <span :if={@goal.retroactive}>· rückwirkend</span>
          </p>
        </div>
        <div class="flex flex-wrap gap-2 text-sm">{render_slot(@actions)}</div>
      </div>

      {render_slot(@inner_block)}

      <%= if @progress.results == [] do %>
        <p class="mt-3 text-sm text-slate-500">
          Noch keine passenden Spiele seit dem Anlegen – das nächste Spiel wird automatisch geprüft.
        </p>
      <% else %>
        <.strip id={"goal-#{@goal.id}-strip"} results={@progress.strip} kind={@goal.kind} />

        <dl class="mt-3 grid grid-cols-2 gap-3 text-sm sm:grid-cols-5">
          <.stat label="Quote (10)" value={rate_text(@progress.rate_10)} />
          <.stat label="Quote (20)" value={rate_text(@progress.rate_20)} />
          <.stat label="Serie" value={streak_text(@progress.current_streak)} />
          <.stat label="Beste Serie" value={streak_text(@progress.best_streak)} />
          <.stat
            label="Trend"
            value={trend_text(@progress.trend)}
            class={trend_class(@progress.trend)}
          />
        </dl>

        <div class="mt-3 flex flex-wrap items-end justify-between gap-3">
          <p :if={@progress.baseline} class="text-xs text-slate-400">
            Ausgangswert vor dem Anlegen: {rate_text(@progress.baseline)}
          </p>
          <.sparkline
            :if={@progress.history != []}
            id={"goal-#{@goal.id}-history"}
            points={@progress.history}
          />
        </div>
      <% end %>
    </article>
    """
  end

  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :class, :string, default: "text-slate-100"

  defp stat(assigns) do
    ~H"""
    <div>
      <dt class="text-xs text-slate-500">{@label}</dt>
      <dd class={["font-semibold", @class]}>{@value}</dd>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :results, :list, required: true
  attr :kind, :atom, required: true

  @doc "✓/✗-Leiste (älteste links); Spiele vor dem Anlegen blasser."
  def strip(assigns) do
    ~H"""
    <ol id={@id} class="mt-3 flex flex-wrap gap-1" aria-label="Letzte Spiele">
      <li
        :for={result <- @results}
        title={"#{date(result.ended_at)} · #{Goals.format_value(@kind, result.value)}"}
        data-status={result.status}
        class={[
          "flex h-6 w-6 items-center justify-center rounded text-xs font-bold",
          status_class(result.status),
          result.before_goal? && "opacity-50"
        ]}
      >
        {status_icon(result.status)}
      </li>
    </ol>
    """
  end

  attr :id, :string, required: true
  attr :points, :list, required: true

  @doc "Kleiner Verlauf der gleitenden Quote (0–100 %)."
  def sparkline(assigns) do
    assigns = assign(assigns, :path, sparkline_points(assigns.points))

    ~H"""
    <figure id={@id} class="flex items-center gap-2 text-xs text-slate-500">
      <figcaption>Verlauf</figcaption>
      <svg viewBox="0 0 100 30" class="h-8 w-28" preserveAspectRatio="none" aria-hidden="true">
        <line x1="0" y1="15" x2="100" y2="15" class="stroke-slate-700" stroke-dasharray="2 2" />
        <polyline points={@path} fill="none" class="stroke-emerald-400" stroke-width="1.5" />
      </svg>
    </figure>
    """
  end

  defp sparkline_points([single]), do: sparkline_points([single, single])

  defp sparkline_points(points) do
    step = 100 / (length(points) - 1)

    points
    |> Enum.with_index()
    |> Enum.map_join(" ", fn {value, i} ->
      "#{Float.round(i * step, 1)},#{Float.round(28 - (value || 0) * 0.26, 1)}"
    end)
  end

  # ---------------------------------------------------------------------------
  # Spielauswertung: „Deine Ziele“
  # ---------------------------------------------------------------------------

  attr :result, Phoenix.LiveView.AsyncResult, required: true
  attr :goals_path, :string, required: true

  def review_section(assigns) do
    ~H"""
    <section
      id="review-goals"
      class="rounded-2xl border border-slate-800 bg-slate-900/70 p-4"
    >
      <div class="mb-3 flex items-center justify-between">
        <h2 class="text-sm font-semibold uppercase tracking-wider text-slate-400">Deine Ziele</h2>
        <.link navigate={@goals_path} class="text-sm text-emerald-400 hover:text-emerald-300">
          Ziele verwalten
        </.link>
      </div>
      <.async_result :let={items} assign={@result}>
        <:loading>
          <p class="text-sm text-slate-500">Wird geladen …</p>
        </:loading>
        <:failed>
          <p class="text-sm text-slate-500">Konnte nicht geladen werden.</p>
        </:failed>
        <p :if={items == []} class="text-sm text-slate-500">
          Keine aktiven Ziele für dieses Spiel.
        </p>
        <ul :if={items != []} class="divide-y divide-slate-800">
          <li
            :for={{goal, result} <- items}
            id={"review-goal-#{goal.id}"}
            data-status={result.status}
            class="flex items-center gap-3 py-2 text-sm"
          >
            <span class={[
              "flex h-6 w-6 shrink-0 items-center justify-center rounded text-xs font-bold",
              status_class(result.status)
            ]}>
              {status_icon(result.status)}
            </span>
            <span class="flex-1 text-slate-200">{Goals.describe(goal)}</span>
            <span class="text-slate-400">
              {if result.status == :unmeasurable,
                do: "nicht messbar",
                else: Goals.format_value(goal.kind, result.value)}
            </span>
          </li>
        </ul>
      </.async_result>
    </section>
    """
  end

  # ---------------------------------------------------------------------------
  # Übersicht-Kachel
  # ---------------------------------------------------------------------------

  attr :result, Phoenix.LiveView.AsyncResult, required: true
  attr :goals_path, :string, required: true

  def dashboard_tile(assigns) do
    ~H"""
    <DashboardComponents.tile id="dashboard-goals" title="Ziele">
      <:actions>
        <.link navigate={@goals_path} class="text-emerald-400 hover:text-emerald-300">
          Alle Ziele
        </.link>
      </:actions>
      <.async_result :let={progress} assign={@result}>
        <:loading>
          <p class="text-sm text-slate-500">Wird geladen …</p>
        </:loading>
        <:failed>
          <p class="text-sm text-slate-500">Konnte nicht geladen werden.</p>
        </:failed>
        <p :if={progress == []} class="text-sm text-slate-500">
          Noch keine Ziele.
          <.link navigate={@goals_path} class="text-emerald-400">Ziel anlegen</.link>
        </p>
        <ul :if={progress != []} class="space-y-2 text-sm">
          <li
            :for={p <- progress}
            id={"dashboard-goal-#{p.goal.id}"}
            class="flex items-center justify-between gap-3"
          >
            <span class="text-slate-200">{Goals.describe(p.goal)}</span>
            <span class={["font-semibold", rate_class(p.rate_10.rate)]}>
              {rate_text(p.rate_10)}
            </span>
          </li>
        </ul>
        <p :if={progress != []} class="mt-2 text-xs text-slate-500">Quote der letzten 10 Spiele</p>
      </.async_result>
    </DashboardComponents.tile>
    """
  end

  # ---------------------------------------------------------------------------

  defp status_icon(:met), do: "✓"
  defp status_icon(:missed), do: "✗"
  defp status_icon(:unmeasurable), do: "–"

  defp status_class(:met), do: "bg-emerald-500/20 text-emerald-300"
  defp status_class(:missed), do: "bg-rose-500/20 text-rose-300"
  defp status_class(:unmeasurable), do: "bg-slate-800 text-slate-500"

  @doc ~S|Quote als Text ("7/10 · 70 %"), ohne messbare Spiele "–".|
  def rate_text(%{measured: 0}), do: "–"

  def rate_text(%{met: met, measured: measured, rate: rate}),
    do: "#{met}/#{measured} · #{round(rate)} %"

  defp rate_class(nil), do: "text-slate-500"
  defp rate_class(rate) when rate >= 70, do: "text-emerald-300"
  defp rate_class(rate) when rate >= 40, do: "text-amber-300"
  defp rate_class(_rate), do: "text-rose-300"

  defp streak_text(1), do: "1 Spiel"
  defp streak_text(n), do: "#{n} Spiele"

  defp trend_text(:up), do: "↑ besser"
  defp trend_text(:down), do: "↓ schlechter"
  defp trend_text(:flat), do: "→ gleich"
  defp trend_text(nil), do: "–"

  defp trend_class(:up), do: "text-emerald-300"
  defp trend_class(:down), do: "text-rose-300"
  defp trend_class(_trend), do: "text-slate-300"

  defp date(nil), do: "–"
  defp date(%DateTime{} = dt), do: Calendar.strftime(dt, "%d.%m.%Y")
end
