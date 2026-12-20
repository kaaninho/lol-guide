defmodule ElixirLolCodeWeb.ChampSelectComponents do
  @moduledoc """
  Darstellung der Champion-Auswahl-Hilfe (`ChampSelect.Session`, `ChampSelect.Advice`):
  Kachel auf der Übersicht (`tile/1`, ersetzt dort die Live-Kachel) und die Abschnitte der
  Seite `ChampSelectLive`. Reine Funktionskomponenten; nur Champions, keine Spielernamen.
  """
  use ElixirLolCodeWeb, :html

  alias ElixirLolCode.ChampSelect.{Advice, DraftBonus, Session, Suggestion}
  alias ElixirLolCodeWeb.{DDragon, MetaComponents}

  # ---------------------------------------------------------------------------
  # Kachel (Übersicht)
  # ---------------------------------------------------------------------------

  attr :session, Session, required: true
  attr :advice, Advice, default: nil
  attr :version, :string, required: true
  attr :path, :string, required: true

  @doc "Kachel „Champion-Auswahl“ mit Top-3-Picks und Top-3-Bans (volle Breite)."
  def tile(assigns) do
    ~H"""
    <section
      id="dashboard-live"
      data-state="champ_select"
      class="rounded-2xl border border-sky-500/60 bg-gradient-to-r from-sky-950/60 via-slate-900/80 to-slate-900/70 p-4 shadow-lg shadow-sky-950/40 sm:p-5"
    >
      <.head session={@session} advice={@advice} />

      <p :if={!@advice} id="champ-select-loading" class="mt-4 text-sm text-slate-400">
        Vorschläge werden berechnet …
      </p>

      <div :if={@advice} class="mt-4 grid gap-4 md:grid-cols-2">
        <div id="champ-select-picks">
          <p class="mb-2 text-xs uppercase tracking-wide text-slate-500">{picks_title(@advice)}</p>
          <.suggestions
            suggestions={Enum.take(@advice.picks, 3)}
            names={@advice.names}
            version={@version}
            empty="Keine eigenen Spiele in dieser Rolle – noch kein Pool."
          />
        </div>
        <div id="champ-select-bans">
          <p class="mb-2 text-xs uppercase tracking-wide text-slate-500">Bannen</p>
          <.suggestions
            suggestions={Enum.take(@advice.bans, 3)}
            names={@advice.names}
            version={@version}
            empty="Kein häufiger Gegner, gegen den du unter 50 % liegst."
          />
        </div>
      </div>

      <div class="mt-4 text-right">
        <.link
          id="champ-select-link"
          navigate={@path}
          class="text-sm font-medium text-sky-200 hover:text-white"
        >
          Zur Champion-Auswahl →
        </.link>
      </div>
    </section>
    """
  end

  # ---------------------------------------------------------------------------
  # Kopf: Phase, Rolle, Lane-Gegner
  # ---------------------------------------------------------------------------

  attr :session, Session, required: true
  attr :advice, Advice, default: nil

  @doc "Kopfzeile: „Champion-Auswahl“, wer dran ist, Rolle und Lane-Gegner."
  def head(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="flex items-center gap-2">
        <span class="h-2.5 w-2.5 animate-pulse rounded-full bg-sky-400" />
        <h2 class="text-sm font-semibold uppercase tracking-wider text-sky-200">
          Champion-Auswahl
        </h2>
        <span
          :if={@session.my_action}
          id="champ-select-turn"
          class="rounded-full bg-amber-500/20 px-2 py-0.5 text-xs font-semibold text-amber-300"
        >
          {turn_text(@session.my_action)}
        </span>
      </div>
      <p id="champ-select-role" class="text-sm text-slate-300">
        {role_text(@session, @advice)}
        <span :if={@advice && @advice.opponent} id="champ-select-opponent">
          · gegen
          <span class="font-semibold text-slate-100">{name(@advice.names, @advice.opponent)}</span>
          <span
            :if={@advice.opponent_basis == :meta_role}
            class="text-xs text-slate-500"
            title="Gegner-Positionen sind in der Auswahl verborgen – einziger Gegner, der diese Rolle laut Meta meist spielt"
          >
            (vermutlich)
          </span>
        </span>
      </p>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Vorschlagsliste
  # ---------------------------------------------------------------------------

  attr :suggestions, :list, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true
  attr :empty, :string, required: true
  attr :id, :string, default: nil

  attr :card, :map,
    default: nil,
    doc:
      "`%{puuid, role, notes_path, games_path}` → Matchup-Vorschläge klappen die Matchup-Karte " <>
        "des Pick-Helfers auf (`PickCardComponent`); `nil` = nur Liste"

  @doc """
  Liste von `Suggestion`s mit Icon, gemischter Winrate, Begründung und Meta-Herkunft.
  Mit `card` sind Vorschläge gegen einen Lane-Gegner aufklappbar.
  """
  def suggestions(assigns) do
    ~H"""
    <p :if={@suggestions == []} class="text-sm text-slate-500">{@empty}</p>
    <ol :if={@suggestions != []} id={@id} class="space-y-2">
      <li
        :for={suggestion <- @suggestions}
        data-champion={suggestion.champion}
        class="rounded-lg bg-slate-950/60 px-3 py-2"
      >
        <.card_toggle card={@card} suggestion={suggestion} names={@names}>
          <.suggestion_row suggestion={suggestion} names={@names} version={@version} />
        </.card_toggle>
      </li>
    </ol>
    """
  end

  attr :card, :map, default: nil
  attr :suggestion, Suggestion, required: true
  attr :names, :map, required: true
  slot :inner_block, required: true

  defp card_toggle(
         %{card: card, suggestion: %Suggestion{basis: :matchup, opponent: opponent}} = assigns
       )
       when is_map(card) and is_binary(opponent) do
    ~H"""
    <.live_component
      module={ElixirLolCodeWeb.PickCardComponent}
      id={"champ-select-card-#{@suggestion.champion}"}
      puuid={@card.puuid}
      champion={@suggestion.champion}
      opponent={@suggestion.opponent}
      role={@card.role}
      kind={:pick}
      names={@names}
      notes_path={@card.notes_path}
      games_path={@card.games_path}
    >
      {render_slot(@inner_block)}
    </.live_component>
    """
  end

  defp card_toggle(assigns), do: ~H"{render_slot(@inner_block)}"

  attr :suggestion, Suggestion, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true

  defp suggestion_row(assigns) do
    ~H"""
    <div class="flex items-start gap-3">
      <img
        src={DDragon.champion_icon_url(@version, @suggestion.champion)}
        alt=""
        class="h-9 w-9 shrink-0 rounded-lg bg-slate-800"
      />
      <div class="min-w-0 flex-1">
        <div class="flex flex-wrap items-baseline justify-between gap-2">
          <span class="font-semibold text-slate-100">{name(@names, @suggestion.champion)}</span>
          <span
            class={[
              "text-sm font-semibold tabular-nums",
              MetaComponents.win_rate_class(@suggestion.win_rate.value)
            ]}
            title={rate_title(@suggestion)}
          >
            {pct(@suggestion.win_rate.value)}
          </span>
        </div>
        <p class="text-xs text-slate-400">{@suggestion.reason}</p>
        <.draft_reasons draft={@suggestion.draft} />
        <p
          :if={@suggestion.frequency}
          class="ban-value text-[11px] text-slate-500"
          title="Bann-Wert = (50 % − deine Winrate gegen ihn) × Chance, dass er dein Lane-Gegner ist"
        >
          Bann bringt ≈ {decimal(@suggestion.score, 2)} Prozentpunkte Winrate je Spiel
          (Chance auf ihn ≈ {decimal(@suggestion.frequency, 1)} %)
        </p>
        <MetaComponents.meta_source
          :if={@suggestion.meta_source}
          source={@suggestion.meta_source}
          class="text-[11px] text-slate-500"
        />
      </div>
    </div>
    """
  end

  attr :counters, :list, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true

  attr :card, :map,
    required: true,
    doc: "`%{puuid, role, notes_path, games_path}` für die Matchup-Karte (`PickCardComponent`)"

  @doc """
  „Starke Konter (nicht in deinem Pool)“: Meta-Konter gegen den Lane-Gegner (`PickHelper.Counter`)
  mit Meta-Winrate, Begründung (inkl. Draft-Lage) und aufklappbarer Matchup-Karte.
  """
  def counters(assigns) do
    ~H"""
    <p :if={@counters == []} id="champ-select-no-counters" class="text-sm text-slate-500">
      Kein klarer Meta-Konter außerhalb deines Pools (mind. 50 Meta-Spiele, ab 52 %).
    </p>
    <ol :if={@counters != []} class="space-y-2">
      <li
        :for={counter <- @counters}
        data-champion={counter.champion}
        class="rounded-lg bg-slate-950/60 px-3 py-2"
      >
        <.live_component
          module={ElixirLolCodeWeb.PickCardComponent}
          id={"champ-select-counter-#{counter.champion}"}
          puuid={@card.puuid}
          champion={counter.champion}
          opponent={counter.opponent}
          role={@card.role}
          kind={:counter}
          names={@names}
          notes_path={@card.notes_path}
          games_path={@card.games_path}
        >
          <div class="flex items-start gap-3">
            <img
              src={DDragon.champion_icon_url(@version, counter.champion)}
              alt=""
              class="h-9 w-9 shrink-0 rounded-lg bg-slate-800"
            />
            <div class="min-w-0 flex-1">
              <div class="flex flex-wrap items-baseline justify-between gap-2">
                <span class="font-semibold text-slate-100">{name(@names, counter.champion)}</span>
                <span
                  class={[
                    "text-sm font-semibold tabular-nums",
                    MetaComponents.win_rate_class(counter.meta_win_rate)
                  ]}
                  title={"Meta-Winrate gegen #{name(@names, counter.opponent)} aus #{counter.meta_games} Spielen"}
                >
                  {pct(counter.meta_win_rate)}
                </span>
              </div>
              <p :for={reason <- counter.reasons} class="text-xs text-slate-400">{reason}</p>
              <MetaComponents.meta_source
                :if={counter.meta_source}
                source={counter.meta_source}
                class="text-[11px] text-slate-500"
              />
            </div>
          </div>
        </.live_component>
      </li>
    </ol>
    """
  end

  attr :draft, DraftBonus, default: nil
  attr :id, :string, default: nil

  @doc """
  Begründungen der Draft-Lage (eigenes Team, sichtbare Gegner) als kurze Zeilen; grün für
  Zuschläge, rot für Abschläge, Hinweis bei gedeckelter Summe.
  """
  def draft_reasons(assigns) do
    ~H"""
    <ul
      :if={@draft && @draft.reasons != []}
      id={@id}
      data-draft-points={@draft.points}
      class="mt-1 space-y-0.5 text-xs"
    >
      <li
        :for={reason <- @draft.reasons}
        data-kind={reason.kind}
        class={if reason.points > 0, do: "text-emerald-300/90", else: "text-rose-300/90"}
      >
        Team: {reason.text}
      </li>
      <li :if={@draft.capped?} class="text-slate-500">
        Draft-Zuschlag gedeckelt auf {signed(@draft.points)} – das Matchup zählt mehr.
      </li>
    </ul>
    """
  end

  # ---------------------------------------------------------------------------
  # Auswahl-Übersicht (Seite)
  # ---------------------------------------------------------------------------

  attr :session, Session, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true

  @doc "Gebannte, eigene Team-Picks und Gegner-Picks als Icons (nur Champions)."
  def board(assigns) do
    ~H"""
    <dl id="champ-select-board" class="grid gap-3 text-sm sm:grid-cols-3">
      <div>
        <dt class="text-xs uppercase tracking-wide text-slate-500">Dein Team</dt>
        <dd class="mt-1 flex flex-wrap gap-1">
          <.icon_chip
            :for={champion <- team(@session)}
            champion={champion}
            names={@names}
            version={@version}
          />
          <span :if={team(@session) == []} class="text-slate-500">noch keine Picks</span>
        </dd>
      </div>
      <div id="champ-select-enemies">
        <dt class="text-xs uppercase tracking-wide text-slate-500">Gegner</dt>
        <dd class="mt-1 flex flex-wrap gap-1">
          <.icon_chip
            :for={enemy <- @session.enemies}
            champion={enemy.champion}
            names={@names}
            version={@version}
          />
          <span :if={@session.enemies == []} class="text-slate-500">noch keine Picks</span>
        </dd>
      </div>
      <div id="champ-select-banned">
        <dt class="text-xs uppercase tracking-wide text-slate-500">Gebannt</dt>
        <dd class="mt-1 flex flex-wrap gap-1">
          <.icon_chip
            :for={champion <- @session.bans}
            champion={champion}
            names={@names}
            version={@version}
            banned
          />
          <span :if={@session.bans == []} class="text-slate-500">keine</span>
        </dd>
      </div>
    </dl>
    """
  end

  attr :champion, :string, required: true
  attr :names, :map, required: true
  attr :version, :string, required: true
  attr :banned, :boolean, default: false

  defp icon_chip(assigns) do
    ~H"""
    <img
      src={DDragon.champion_icon_url(@version, @champion)}
      alt={name(@names, @champion)}
      title={name(@names, @champion)}
      class={["h-8 w-8 rounded bg-slate-800", @banned && "opacity-50 grayscale"]}
    />
    """
  end

  # ---------------------------------------------------------------------------
  # Hilfen
  # ---------------------------------------------------------------------------

  @doc "Überschrift der Pick-Liste (mit Lane-Gegner, falls bekannt)."
  def picks_title(%Advice{opponent: nil}), do: "Picks aus deinem Pool"

  def picks_title(%Advice{opponent: opponent, names: names}),
    do: "Picks gegen #{name(names, opponent)}"

  defp team(%Session{my_champion: mine, allies: allies}) do
    ([mine] ++ Enum.map(allies, & &1.champion)) |> Enum.reject(&is_nil/1)
  end

  defp turn_text(:ban), do: "Du bannst gerade"
  defp turn_text(:pick), do: "Du wählst gerade"

  defp role_text(_session, %Advice{role: nil}), do: "Rolle unbekannt"

  defp role_text(_session, %Advice{role: role, role_source: :main_role}),
    do: "Rolle: #{MetaComponents.role_label(role)} (deine Hauptrolle)"

  defp role_text(_session, %Advice{role: role}), do: "Rolle: #{MetaComponents.role_label(role)}"
  defp role_text(%Session{role: nil}, nil), do: "Rolle wird ermittelt …"
  defp role_text(%Session{role: role}, nil), do: "Rolle: #{MetaComponents.role_label(role)}"

  defp rate_title(%Suggestion{win_rate: blended}) do
    own = if blended.own, do: "du #{pct(blended.own)} (#{blended.own_games})", else: "du –"

    meta =
      if blended.meta, do: "Meta #{pct(blended.meta)} (#{blended.meta_games})", else: "Meta –"

    "Gemischte Winrate: #{own} · #{meta}"
  end

  defp name(names, id), do: Map.get(names, id, id)

  defp signed(points) when points > 0, do: "+#{points}"
  defp signed(points) when points < 0, do: "−#{-points}"
  defp signed(_points), do: "±0"

  defp decimal(value, decimals),
    do:
      (value / 1)
      |> Float.round(decimals)
      |> :erlang.float_to_binary(decimals: decimals)
      |> String.replace(".", ",")

  defp pct(nil), do: "–"

  defp pct(value) when is_number(value),
    do:
      (value / 1)
      |> Float.round(1)
      |> :erlang.float_to_binary(decimals: 1)
      |> String.replace(".", ",")
      |> Kernel.<>(" %")
end
