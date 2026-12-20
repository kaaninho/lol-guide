# Stand / Übergabe – RiftLedger

Kurzüberblick für eine neue Claude-Code-Session (oder einen neuen Rechner). Architektur, Regeln und
Git-Workflow stehen in [`CLAUDE.md`](../CLAUDE.md), Schnellstart und Insights-Tabelle in
[`README.md`](../README.md) – hier nur, was dort fehlt. Im Code heißt die App noch `ElixirLolCode`.

## 1. Einrichtung auf neuem Rechner

1. Elixir/Erlang installieren (Windows: `winget install ElixirLang.Elixir`; Versionen siehe README).
2. `git clone https://github.com/kaaninho/lol-guide` → `cd lol-guide` → `mix setup`.
3. `RIOT_API_KEY` als Umgebungsvariable setzen (siehe README; Dev-Key läuft nach 24 h ab; nie committen).
4. `mix phx.server` → <http://localhost:4000>. Claude Code im Projektordner starten.

- **Daten:** `elixir_lol_code_dev.db` (SQLite) ist nicht im Git. Entweder vom alten Rechner kopieren oder
  auf der Profilseite „Historie laden (bis 1000)“ – dauert wegen Rate-Limit ca. 30 Min. Builds und
  Lane-Phase werden beim ersten Seitenaufruf aus den gespeicherten Spielen neu abgeleitet.
- **Windows-Falle:** Nach einem Erlang-Update kann `bin\erl.ini` noch auf die alte erts-Version zeigen
  („corrupt atom table“) → Erlang sauber neu installieren bzw. `erl.ini` korrigieren.

## 2. Features (Stand jetzt)

Alle Spieler-Routen unter `/summoners/:platform/:riot_id` (Router: `lib/elixir_lol_code_web/router.ex`).

| Feature | Route | Inhalt |
|---|---|---|
| Suche | `/search` | Riot-ID + Plattform (`/` = Übersicht) |
| Übersicht | `/` | Standardspieler (Config `:dashboard, default_player`, sonst Auto-Sync-Spieler mit den meisten Spielen): Live-Game (volle Breite), Letztes Spiel – Auswertung (volle Breite), Deine Form, Deine Champions im Patch, Daten & Crawler, Patch-Änderungen; ohne getrackten Spieler Leerseite mit Suche |
| Spielauswertung | `…/games/:match_id` | Ein gespeichertes Solo/Duo-Spiel: Werte bei 10/15 Min. vs. Meta-Matchup bzw. eigene Historie (mit Herkunft), KDA, Tode vor Min. 15, Build vs. Meta, 1–3 Hinweise; Link „Auswertung“ in der Spieleliste des Profils |
| Profil | `…` | Rang, letzte 20 Spiele, Sync-Panel (Auto-/Manuell-Sync, Backfill bis 1000 Solo/Duo-Spiele inkl. Timeline), Riot-Anfragekontingent pro Stunde, Rangverlauf |
| Erkenntnisse | `…/insights` | Reiter (`?tab=`): Überblick (Übersicht, Pick-Helfer mit Pool-Score eigene+Meta und Meta-Kontern, je mit Begründung und aufklappbarer Matchup-Karte, ohne Gegner „Sicherste Blind-Picks“, Kurzfazit-Kacheln), Matchups, Champions, Pool (Pool-Planer), Lane, Tode, Team & Duo, Gewohnheiten (Tilt/Sessions, Tageszeit/Wochentag, Spiellänge), Objectives, Patches; globale Filter in der URL (Champion, Rolle, Zeitraum, Mind. Spiele, Suche); Tabellen Top 10 + „weitere anzeigen“; einklappbare Abschnitte mit Kurzfazit (Details: README) |
| Ziele | `…/goals` | Trainingsziele (CS @10, CS/Min, Tode, Kontrollwards, Vision/Min, Goldvorsprung @15, Kill-Beteiligung, kein Tod vor Min. X), optional je Champion/Rolle; je Ziel ✓/✗-Leiste der letzten 20 Spiele, Quote 10/20, Serie/beste Serie, Trend, Verlauf; anlegen/bearbeiten/archivieren, „rückwirkend“ = Ausgangswert aus den 20 Spielen davor. Dazu „Deine Ziele“ in der Spielauswertung und Kachel „Ziele“ auf der Übersicht |
| Lane-Phase | `…/lane` | Minute 1–15 je Champion/Matchup: Ø-Diff-Kurven Gold/CS/XP, Tode nach Minute, Minikarte, Tipps |
| Builds | `…/builds` | Item-Kerne, Runen, Beschwörerzauber, Skill-Reihenfolge mit Winrate je Champion/Gegner |
| Notizen | `…/notes` | Eigene Notizen je Matchup (eigener Champion vs. Lane-Gegner), gegen einen Champion allgemein oder zum eigenen Champion; Liste filterbar nach Champion (`?filter=`), Neu/Bearbeiten/Löschen (mit Bestätigung), Icon-Schnellauswahl; `?champion=&opponent=` öffnet das Formular. Angezeigt und direkt bearbeitbar in Champion-Auswahl, Live-Spiel und Zweitbildschirm; Icon/Link in der Matchup-Tabelle der Erkenntnisse |
| Live-Spiel | `…/live` | laufendes Spiel (Spectator), Lane-Gegner per Heuristik; „Gegner-Team auf einen Blick“ (Schadensprofil, Bedrohungen, wer gefüttert ist, Hinweise); „Nächstes Item“ live aus dem League-Client auf diesem PC: genau ein „Kauf jetzt“ (Kaufpfad oder – bei akuter Lage – Antwort aufs Gegnerteam, ein Begründungssatz, Teilkauf mit aktuellem Gold, Plan der nächsten 2–3 Käufe), darunter aufklappbar Kaufpfad-Details und „Weitere Antworten auf das Gegnerteam“; Matchup-Karte „Dein Matchup“ aus der eigenen Historie; Steckbrief des Lane-Gegners (Rang, Champion-Erfahrung, Serien; andere Gegner per Klick); Item-Vergleich mit dem Lane-Gegner und Matchup-Spickzettel; Link „Zweitbildschirm öffnen“ |
| Zweitbildschirm | `…/live/screen` | Vollbild ohne Navigationsleiste für Handy/Tablet: Spielzeit/Level/K/D/A, „Kauf jetzt“ mit Teilkauf und Plan, bis zu 2 weitere Antworten auf das Gegnerteam, Item-Vergleich, Spickzettel-Kurzfassung; „Warte auf Spielstart …“ mit automatischem Umschalten; Wake-Lock |
| Champion-Auswahl | `…/champ-select` | Während Pick & Ban im League-Client auf diesem PC: Bans/Picks beider Teams (nur Champions), Pick-Vorschläge aus dem eigenen Pool (gegen den Lane-Gegner, sonst allgemein) mit Zu-/Abschlag aus der Draft-Lage (eigenes Team, sichtbare Gegner) und Begründung, „Starke Konter (nicht in deinem Pool)“ gegen den Lane-Gegner (Matchup-Karte aufklappbar) und Ban-Vorschläge (Bedrohung × Häufigkeit, Top 3), je mit gemischter Winrate eigene/Meta und Herkunft; ohne bekannten Lane-Gegner „Blind-Pick“ (Gegner-Vorhersage mit Icons, Bewertung des eigenen Hovers, sicherste Blind-Picks); Navigation: „Live“. Auf der Übersicht ersetzt die Kachel „Champion-Auswahl“ (Top 3 Picks/Bans) dann die Live-Kachel |
| Einstellungen | `/settings` | Abschnitte: Dein Spieler (Standardspieler aus den getrackten), League-Client (Lockfile-Pfad + „Prüfen“, zeigt nur den Port), Meta-Crawler (läuft/pausiert, Ligen, Anteil gezielter Pool-Spiele, Hintergrundanteil des Riot-Kontingents), Eigener Sync (Intervall), Meta-Bereinigung (behaltene Patches), Nach dem Spiel (Sync an/aus, Wartezeit), Server-Ausgaben (Terminal-Logs je Kategorie, Standard alle aus) |
| Meta | `/meta`, `/meta/:champion` | Tierliste je Rolle aus Silber/Gold-Spielen des Meta-Crawlers (Winrate, vorsichtige Winrate, Pick-Rate, KDA, Schadensprofil, „Dein Pool“), Champion-Detail mit Matchups (Ø Gold/CS @10/@15), Builds und „Änderung zum Vorpatch“; oben Status-Panel des Crawlers (live, Pausieren/Fortsetzen, Speicherbelegung/Bereinigung); Filter in der URL |

**Navigation:** feste Leiste oben (`Layouts.nav_bar/1`) mit Übersicht, Live, Spiele, Erkenntnisse, Ziele, Lane, Builds,
Notizen, Meta, Suchfeld (Riot-ID + Server) und rechts Zahnrad „Einstellungen“. `@nav` setzt der `on_mount`-Hook `ElixirLolCodeWeb.NavHook` (in
`use ElixirLolCodeWeb, :live_view`) bei jedem `handle_params` aus dem Pfad (rein: `ElixirLolCodeWeb.Nav`).
Spieler-Links zeigen auf den angesehenen Spieler, sonst auf den Standardspieler (`Dashboard.default_player/0`,
derselbe wie auf der Übersicht); ohne Spieler ausgeblendet.
Neue LiveViews brauchen nichts zu tun; neue Bereiche in `Nav` (Pfad → Bereich) und `Layouts` (Link) ergänzen.

UI auf Deutsch; echte Champion-Namen und Bildversion aus Data Dragon.

## 3. Architektur-Landkarte

FC/IS + Ports & Adapters, Regeln in `CLAUDE.md`. Je Feature: Shell `lib/elixir_lol_code/<feature>.ex`, Core
`lib/elixir_lol_code/<feature>/core.ex` (+ `structs.ex`).

| Port (`Ports.*`) | Prod-Adapter | Test-Adapter |
|---|---|---|
| `RiotApi` | `RiotRateLimited` → delegiert an `RiotHttp` (`:riot_api_inner`) | `RiotFake` |
| `MatchStore` | `MatchStoreEcto` | `MatchStoreMemory` |
| `RankHistoryStore` | `RankHistoryStoreEcto` | `RankHistoryStoreMemory` |
| `LaneStore` | `LaneStoreEcto` | `LaneStoreMemory` |
| `DeathStore` (Tabellen `death_event_games`, `death_events`) | `DeathStoreEcto` | `DeathStoreMemory` |
| `BuildStore` | `BuildStoreEcto` | `BuildStoreMemory` |
| `GameData` (Data Dragon) | `DDragonHttp` | `GameDataFake` |
| `LiveClient` (Live Client Data API, `https://127.0.0.1:2999`) | `LiveClientHttp` | `LiveClientFake` |
| `ChampSelectClient` (League-Client-API „LCU“, Lockfile) | `ChampSelectHttp` | `ChampSelectFake` |
| `SettingsStore` (Tabelle `app_settings`, Schlüssel → JSON) | `SettingsStoreEcto` | `SettingsStoreMemory` |
| `GoalsStore` (Tabelle `goals`) | `GoalsStoreEcto` | `GoalsStoreMemory` |
| `NotesStore` (Tabelle `matchup_notes`) | `NotesStoreEcto` | `NotesStoreMemory` |
| `PickSnapshotStore` (Tabelle `pick_snapshots`) | `PickSnapshotStoreEcto` | `PickSnapshotStoreMemory` |

- **Shells:** `Dashboard` (Übersicht, Core `Dashboard.Core`), `Deaths` (Todes-Analyse, Core `Deaths.Core`), `LiveCompanion` (Item-Vergleich, Spickzettel, Core `LiveCompanion.Core`), `Goals` (Trainingsziele, Core `Goals.Core`), `MetaRetention` (Bereinigung alter Meta-Patches, Core `MetaRetention.Core`), `Notes` (Matchup-Notizen, Core `Notes.Core`), `PickFeedback` (Wie gut ist der Picker?, Core `PickFeedback.Core`), `PickHelper` (Pick-Helfer, Core `PickHelper.Core`), `PostGame` (Spielauswertung, Core `PostGame.Core`), `Profiles`, `Sync` (`Sync.Supervisor`, `Worker`, `Runner`, `AutoScheduler`), `Insights`,
  `RankHistory`, `LaneDetails`, `Builds`, `LiveGame` (+ `LiveGame.Opponent`), `LiveClient`, `ItemAdvice`, `EnemyTeam`, `Matchups`, `Meta` (Lesen), `PatchDiff` (Patch-Vergleich, Core `PatchDiff.Core`), `Champions`, `StaticData`; dazu `RateLimiter`
  (GenServer, Core in `RateLimit.Core`/`RateLimit.Budget`).
- **Contract-Tests** für Store-Ports: `test/support/*_contract.ex` (laufen gegen Ecto- und Memory-Adapter).
- **Konfig** (`config/config.exs`, Test-Overrides in `config/test.exs`; vieles davon ist zur Laufzeit unter `/settings` überschreibbar): Adapter-Schlüssel `:settings_store`, `:riot_api`,
  `:riot_api_inner`, `:notes_store`, `:pick_snapshot_store`, `:match_store`, `:rank_history_store`, `:lane_store`, `:build_store`, `:game_data`, `:live_client`, `:champ_select_client`
  (+ `ChampSelectHttp, lockfile_path:`); `ElixirLolCode.RateLimiter` (`limits`, `background_share: 0.7`); `:auto_sync_interval_ms` (15 min, Test: `nil`);
  `:ddragon_version` (Fallback); `:riot_api_key` aus `RIOT_API_KEY` (`config/runtime.exs`).

## 4. Offene Punkte / Ideen

**Navigation**
- [ ] Standardspieler ist eine Heuristik (Auto-Sync, dann Backfill-Fortschritt), nicht „zuerst angelegt“:
  `list_tracked_players` liefert laut Vertrag nach PUUID sortiert und ohne Anlagezeitpunkt.
**Übersicht (`DashboardLive`, `Dashboard`, `Dashboard.Core`)**
- Standardspieler: `config :elixir_lol_code, :dashboard, default_player: "kaaninho#EUW", default_platform: "euw1"`;
  ist er nicht getrackt → Auto-Sync-Spieler mit den meisten Spielen (der Port kennt kein Anlegedatum).
- Live-Kachel: alle 5 s `LiveClient.snapshot/0` (nur `127.0.0.1:2999`, keine Riot-Anfrage); im Spiel
  Lane-Gegner (gleiche Rolle laut Client, sonst häufigster Lane-Gegner der Historie), `ItemAdvice.advise/2`
  und einmal je Champion/Gegner `Matchups.card/3` (eigene Bilanz + Meta). Fehler des Clients = „Nicht im Spiel“.
- Form/Champions: ein Laden der Spiele → `Dashboard.Core.form/1`, `top_hint/1` (Tilt, lange Sessions,
  stärkster Champion, schwächstes Matchup; ≥ 8 Punkte Abstand zur Gesamt-Winrate), `top_champions/2`
  (Top 5 aus den letzten 100 Mid/Top-Spielen) + `Meta.champion_strength/2`; neu geladen nach jedem Sync.
- Daten & Crawler: Sync-Status (PubSub), `MetaCrawl.status/0` (PubSub, Pausieren/Fortsetzen), Riot-Kontingent
  (`Sync.request_budget/1`, alle 5 s), API-Key-Zustand aus `RIOT_API_KEY` + `:unauthorized`/`:forbidden` im
  Sync bzw. „API-Key“ in `last_error` des Crawlers.
- [ ] Noch nie gegen ein echtes laufendes Spiel getestet; Spielzeit läuft nur im 5-s-Takt weiter.
- [ ] Key-Zustand „abgelaufen“ erst sichtbar, nachdem Sync oder Crawler einen Fehler gemeldet haben.

**Erkenntnisse (`Insights`, `Insights.Filter`, `Insights.Summary`, `InsightsLive`, `InsightsComponents`)**
- Spiele werden einmal geladen (`Insights.player_games/1`); `report_for/3` wertet nur neu aus, wenn sich
  Champion/Rolle/Zeitraum ändern. Mind. Spiele (Standard 3) und Suche (`phx-debounce`) filtern nur Zeilen
  (`Filter.visible_rows/3`, Hinweis „N Zeilen mit weniger Spielen ausgeblendet“); Suche gilt für Champion-Tabellen,
  nicht für Duo-Partner/Patches. „Aktueller Patch“ = jüngster Patch der Historie.
- Kurzfazit (`Summary.build/2`): nur Einträge mit ≥ 5 Spielen (bzw. höherem Filterwert), Tilt ≥ 10; Bester =
  vorsichtige Winrate, Schwierigster = vorsichtige Niederlagenquote; Tilt = Serie ≥ 1 mit < 50 % und ≥ 5 Punkte
  unter „nach 0 Niederlagen“; Tageszeit in 3-Stunden-Fenstern; sonst neutraler Text.
- Kurzfazit-Töne je Teilaussage: `Summary.build/2`, `LearningCurve.summary/1` und `Deaths.Analysis.summary` liefern
  `[%{tone, text}]` statt eines Strings mit einem Ton. Bestes/Stärkstes grün (nur bei ≥ 50 % bzw. Gold-Vorsprung,
  sonst neutral), Schwächstes/Schwierigstes/Tilt rot (nur bei < 50 % bzw. Gold-Rückstand), Kennzahlen (Duo-Partner,
  Objectives, Ø Tode) neutral. `InsightsComponents.summary_parts/1` rendert die Teile mit neutralem „·“
  (Kacheln und Köpfe der einklappbaren Abschnitte); Kachelrand/-titel bleiben neutral.
- Offen/zu der Abschnitte bleibt bei Server-Updates erhalten (`JS.ignore_attributes("open")`), nicht über Reloads.
- [ ] Pick-Helfer ignoriert die globalen Filter (nutzt alle geladenen Spiele).

**Pick-Helfer (`PickHelper`, `PickHelper.Core`, Überblick der Erkenntnisse)**
- Gegner-Auswahl: Suchfeld `ChampionSearchComponent` (wiederverwendbar, `live/champion_search_component.ex`;
  meldet `{:champion_search, id, champion | nil}` an die LiveView): Tippen filtert serverseitig
  (`Champions.search/4`, pur: Präfix vor Wortanfang vor Teiltreffer, ohne Groß-/Kleinschreibung, Akzente,
  Apostrophe, „&“), Icons, Pfeiltasten + Enter, Escape schließt, Klick wählt; leeres Feld = häufigste eigene
  Lane-Gegner zuerst (`Insights.frequent_enemies/1`), dann alle Champions. Gegner steht nicht in der URL.
  Rolle „automatisch“ = häufigste Meta-Rolle
  des Gegners (`Meta.champion/2`), sonst eigene häufigste Rolle gegen ihn, sonst Hauptrolle; Filter wählbar.
- Kombinierter Score je eigenem Champion (≥ 1 Spiel in der Rolle, Top 10): Matchup = `(S·100 + 20·Meta) / (N + 20)`
  (`Meta.Blend.Core`, eigene Bilanz gegen den Gegner in der Rolle; ohne Meta-Duell Rang mit 50 % als Ersatz,
  Hinweis „nur eigene Spiele“) + Comfort = `clamp(0,5 · ((Sc·100 + 20·b) / (Nc + 20) − b), ±4)` mit b = eigene
  Rollen-Winrate. `PickHelper.Pick` enthält alle Bestandteile (eigene S/N, Meta-WR/Spiele/Quelle, Gewichte,
  Comfort, Endwert) für spätere Begründungen.
- „Starke Konter, die du (fast) nie spielst“: Meta-Duelle gegen den Gegner in der Rolle (`Meta.matchups_against/2`,
  eine Store-Abfrage) mit ≥ 50 Spielen und ≥ 52 %, eigene Spiele mit dem Champion in der Rolle ≤ 2; sortiert nach
  `(Siege·100 + 20·50) / (Spiele + 20)`, Top 5.
- Anzeige: Icon, „≈ 54 %“, darunter „du 3/1 · Meta 52 % (380) · Comfort +1,5 (30 Spiele)“; Tooltip mit Gewichten.
- Begründung je Vorschlag (`PickHelper.Reasons`, pur; Feld `reasons` in `Pick`/`Counter`): 1–3 Sätze nach
  Gewicht sortiert – Matchup (immer; Gewicht |Matchup − 50|: „Deine Bilanz gegen Veigar: 3/1 (75 %) – plus Meta
  54 % aus 380 Spielen.“, unter 3 Spielen „(nur 1 Spiel) – zählt kaum“, „Nur Meta-Daten: …“, „keine Meta-Daten“),
  Comfort ab ±1 Punkt („Comfort-Pick: 61 % in 30 Spielen auf der Mid-Lane.“ / „läuft insgesamt schwächer“, unter
  3 Spielen „Wenig Erfahrung“), Lane-Phase ab 2 eigenen Spielen mit Gold @15 im Matchup (±250 → „stark“/„schwierig“,
  sonst „ausgeglichen“, Gewicht |Gold|/100). Konter: „Meta-Konter: 56 % aus 412 Spielen gegen Veigar – du hast ihn
  noch nie gespielt; lohnt sich zum Üben im Normal Game.“
- Matchup-Karte (`PickHelper.matchup_card/5` → `PickHelper.Card.build/1` → `PickHelper.MatchupCard`, Web:
  `PickCardComponent`): Klick auf einen Vorschlag klappt sie auf, Daten per `assign_async` erst beim ersten
  Öffnen. Inhalt: Begründung (Konter: Konter-Satz), Notiz (`Notes.for_matchup/3`) mit Link „Notiz bearbeiten/
  anlegen“ (`…/notes?champion=&opponent=`), Kern-Build als Item-Icons (eigener bewährter Kern gegen den Gegner →
  eigener in der Rolle, je ≥ 3 Spiele und beste vorsichtige Winrate → Meta-Kern gegen den Gegner, wenn nicht dünn
  → Meta-Kern allgemein), Lane-Werte Gold @15/CS @10 du vs. Meta, letzte 5 Spiele im Matchup mit Link zur
  Spielauswertung, Todes-Muster gegen den Gegner (alle eigenen Champions in der Rolle, `Deaths.Core.analyze/3`,
  ab 10 Toden). Liest nur lokal (keine Ableitung, keine Riot-Anfragen).
- [ ] Karte nutzt nur schon abgeleitete Builds/Tode (Build-Seite bzw. Erkenntnisse vorher einmal geöffnet).
- [ ] Begründungs-Schwellen (Comfort-Satz ±1, Lane ±250 Gold, „wenig“ < 3 Spiele) geschätzt.
- [ ] Schwellen (Comfort 0,5/±4, Konter 50 Spiele/52 %) geschätzt, nicht an echten Crawler-Daten geprüft.
- Champion-IDs: match-v5 schreibt „FiddleSticks“, Data Dragon „Fiddlesticks“. `Champions.Core.canonical_id/1,2`
  (case-insensitiv gegen Data Dragon + bekannte Abweichungen) für Listen, Anzeigenamen, Icons
  (`DDragon.champion_icon_url/2`), Pick-/Konter-Vorschläge und Notizen; Lookups ohne Groß-/Kleinschreibung
  (`Notes.Core.find/3`), Build-Abfragen über alle Schreibweisen (`Champions.spellings/1`). Gespeicherte Daten
  bleiben unverändert. „MonkeyKing“ ist auch in Data Dragon die ID (Anzeige „Wukong“).
- Kern-Build-Icons (Matchup-Karte, Spickzettel im Live-Spiel) mit deutschem Item-Namen als `title`/`alt`.
- [ ] Item-Icons ohne Namen noch in Profil-Spieleliste, Spielauswertung (Build vs. Meta) und Item-Vergleich live.
- Lernkurve (`Insights.LearningCurve`, Reiter „Champions“, `LearningCurveComponents`): Spiele je Champion über die
  ganze Historie chronologisch nummeriert (ab dem ersten gespeicherten Spiel), Filter wählen nur aus, welche Spiele
  eingehen. Stufen 1–3/4–6/7–10/11–20/21–35/36–50/51+, gleitende Winrate über 5 Spiele, Gesamtschnitt = Winrate der
  ganzen Historie. Einschätzung: < 5 Spiele „zu wenige“, < 10 Lernphase, „eingespielt nach ~N“ = erste Stelle mit
  gleitendem Schnitt ≥ Gesamtschnitt, danach nie > 5 Punkte darunter (≥ 5 Kurvenpunkte), sonst Lernphase bei
  steigendem Trend (+10 Punkte), Plateau ab 30 Spielen (letzte 20 nicht ≥ 5 Punkte besser). Neu vs. Gewohnheit:
  Spiel 1–5 vs. ab Spiel 11 (je ≥ 10 Spiele, ±5 Punkte). Kurzfazit-Kachel „Lernkurve“ im Überblick.
- [ ] Lernkurve: „neue Champions“ zählen ab dem ersten gespeicherten Spiel – bei kurzer Historie sind alte
  Champions scheinbar neu.

**Pool-Planer (`PoolPlanner`, `PoolPlanner.Core`, Reiter „Pool“ der Erkenntnisse, `PoolPlannerComponents`)**
- Welche 2–3 Champions decken zusammen die meisten Gegner der Rolle ab? Rolle = globaler Filter, sonst Hauptrolle;
  eigene Spiele = alle geladenen (ohne Zeitraum-/Champion-Filter). Rechnet per `start_async` neu, nur wenn sich die
  Rolle ändert; Kachel „Pool-Planer“ im Überblick (`PoolPlanner.summary/2`: bestes Trio/Duo + Abdeckung, Lücken,
  „Lerne X: +N %“, „dünne Daten“).
- Gegner: eigene Lane-Gegner + Meta-Pickraten der Rolle (`MetaBoard.tier_list/1`, auch dünne Zeilen); Häufigkeit
  `f = (n·100 + 20·Pickrate/2) / (N + 20)` (wie die Bann-Häufigkeit), ohne Meta `n/N`; Top 20, Gewicht = f / Σ f.
- Feld Champion × Gegner = Score von `PickHelper.Core.pick/1` (Mischung k = 20 + Comfort); Meta-Duelle < 10 Spiele
  zählen nicht; ohne eigene Spiele und ohne Meta-Duell unbekannt (nie abgedeckt, nicht im Ø). Spiegel-Duell unbekannt.
- Abdeckung = Σ Gewicht der Gegner mit mind. einem Champion ≥ 50 %; „Ø“ = gewichteter Ø des besten Scores je Gegner
  (nur bekannte); Lücken = Gegner unter 50 %. Rang: Abdeckung, dann Ø.
- Kandidaten: Pool = ≥ 3 Spiele in der Rolle (max. 12); neu = Champions aus `Meta.matchups_against/2` der 20 Gegner
  mit < 3 eigenen Spielen, Top 15 nach Einzel-Abdeckung. Vollständige Suche auf Score-Vektoren: Duos/Trios nur Pool
  und mit genau einem Neuen (je Top 3). Lern-Vorschlag: beste Kombi der Größe min(3, Pool + 1) mit dem Neuen gegen
  die beste Pool-Kombi der Größe min(3, Pool), Gewinn > 0, Top 3 („Lerne Malphite: schließt Lücken gegen …“).
- Hinweise: keine/< 1000 gezählte Meta-Spiele, > 30 % unbekannte Pool-Felder (gewichtet), Pool < 2, < 20 eigene
  Spiele in der Rolle. Matrix „Wer deckt wen ab“: Pool + Top 5 neue × Gegner, farbig (≥ 55/≥ 50/≥ 45/darunter).
- Laufzeit Core (synthetisch: 1000 Spiele, 15 eigene Champions, 20 Gegner × 80 Meta-Duelle, 27 Kandidaten):
  ~ 56 ms Median; dazu 1 Tierliste + 20 `matchups_against`-Abfragen (Meta-Cache 5 Min.).
- [ ] Schwellen (50 %, k = 20, Top 20/12/15, 1000 Meta-Spiele) geschätzt, nicht an echten Crawler-Daten geprüft.
- [ ] Gegner nur Lane-Gegner der Rolle; Jungle/Bot-Duo-Logik wie überall nur über `opponent_champion_name`.

**Todes-Analyse (`Deaths`, `Deaths.Core`, `DeathStore`, `DeathsComponents`)**
- Quelle: gespeicherte Timelines (`MatchStore.raw_timelines/1`, Batches à 25), keine Riot-Anfragen. Abgeleitet wird
  einmal je Spiel und gespeichert (`DeathStore`, Migration `20261219000012`): beim ersten Öffnen der Erkenntnisse
  (eigener `start_async` nach dem Laden der Spiele, andere Reiter sofort nutzbar), danach nur neue Spiele; die
  Spielauswertung leitet ein fehlendes Spiel einzeln ab. Gespeichert werden nur Fakten (Zeit, Position, Seite, Gegner,
  Mitspieler in der Nähe, Trade) – Phase/Bereich/Situation rechnet der Core beim Lesen (Schwellen änderbar ohne Neuableitung).
- Gemessen (synthetisch): Timeline-JSON dekodieren ~27 ms je 360 KB, Ableitung ~2 ms je Spiel; Lesen 800 Spiele/4800 Tode
  ~70 ms, Auswertung ~15 ms. Erstes Backfill bei ~800 echten Timelines (je ~1 MB) grob 1 Minute.
- Einteilung: Phase früh < 14, Mitte 14–25, spät > 25 (Minute abgerundet). Bereich nach Spiegelung roter Spiele an der
  Fluss-Diagonale (`x' = 14800 − y`, `y' = 14800 − x`): Basis ≤ 5000 von der Ecke, Top/Bot = Randstreifen 2200, Mid
  `|x − y| < 1400`, Fluss `|x + y − 14800| < 1300`, sonst Dschungel; eigene Seite = `x + y < 14800`. „Alleine“ = kein
  Mitspieler ≤ 2000 Einheiten im nächsten Frame (≤ 30 s), Trade = eigener Kill/Assist ≤ 15 s davor. Muster ab 10 Toden
  (Schwellen in `Deaths.Core`); Heatmap 10 × 10 aus Sicht der blauen Seite.
- [ ] Positionen der Mitspieler nur minütlich (Frames) → „alleine“ ist eine Näherung; Bereichsgrenzen geschätzt.
- [ ] Backfill nur beim Seitenaufruf, nicht beim Sync; Fortschritt wird nicht angezeigt.
- [ ] Kartenbild nutzt die konfigurierte Data-Dragon-Version (wie Lane-Seite).

**Matchup-Notizen (`Notes`, `Notes.Core`, `NotesLive`, `MatchupNotesComponent`, `NotesComponents`)**
- Tabelle `matchup_notes`: PUUID + eigener Champion + Gegner-Champion (Data-Dragon-IDs, „keiner“ = `""` statt
  NULL, damit der eindeutige Index greift) + Text (max. 2000 Zeichen, Klartext, Zeilenumbrüche bleiben).
  Nur Champion-bezogen – nichts über andere Spieler. Gleicher Schlüssel = Text wird ersetzt.
- Auswahl (`Notes.Core.for_matchup/3`): exaktes Matchup > Gegner allgemein > eigener Champion allgemein; ohne
  bekannten Gegner nur die Notiz zum eigenen Champion. „Notiz bearbeiten“ meint die spezifischste (`edit_key/2`).
- Quellen: Champion-Auswahl = gewählter/gehoverter Champion + Lane-Gegner aus `ChampSelect.suggestions/2`;
  Live-Seite = Spectator-Champion, Gegner aus dem Live-Client (Rolle), wenn dort derselbe Champion spielt, sonst
  Heuristik (`Notes.Core.live_matchup/2`); Zweitbildschirm = nur Live-Client.
- `MatchupNotesComponent` lädt die Notizen einmal je PUUID (lokale Abfrage), nach Speichern/Löschen neu;
  Erkenntnisse laden `Notes.matchup_index/1` einmal beim Laden der Spiele.
- [ ] Notizen auf anderen offenen Seiten (z. B. Zweitbildschirm) aktualisieren sich erst beim Neuladen (kein PubSub).
- [ ] Kein Markdown-Rendering (nur Klartext mit Zeilenumbrüchen).

**Champion-Auswahl (`ChampSelect`, `ChampSelect.Core`, `ChampSelectLive`, `ChampSelectComponents`)**
- Quelle: lokale League-Client-API (LCU), nur `GET /lol-champ-select/v1/session` (404 = keine Auswahl). Port und
  Passwort aus dem Lockfile (`config :elixir_lol_code, ElixirLolCode.Adapters.ChampSelectHttp, lockfile_path:`,
  Default `C:/Riot Games/League of Legends/lockfile`), bei jedem Aufruf frisch gelesen, nie geloggt/gespeichert;
  Basic-Auth `riot:<passwort>`, selbstsigniertes Zertifikat → `verify: :verify_none` nur für `127.0.0.1`.
  Nur lesend – nichts wird gepickt/gebannt; Namen von Mit-/Gegenspielern werden nicht übernommen.
- Rolle: `assignedPosition`, sonst Hauptrolle aus den eigenen Spielen. Lane-Gegner: gleiche Position laut Session,
  sonst der EINZIGE gepickte Gegner, dessen Meta-Hauptrolle (`Meta.champion/2`, Rolle `nil`) die eigene ist.
- Picks: Top 6 eigene Champions in der Rolle ohne gebannte/gepickte/von Mitspielern gehoverte; Lane-Gegner bekannt →
  eigene Bilanz gegen ihn (in der Rolle) + `Meta.matchup/3`, Rang = Score des Pick-Helfers (`PickHelper.Core.pick/1`,
  Mischung + Comfort, Begründung = erste 2 Sätze von `PickHelper.Reasons`, Klick öffnet die Matchup-Karte des
  Pick-Helfers); sonst eigene Bilanz in der Rolle + `Meta.champion/2`, gemischt mit
  `Meta.Blend.Core` (k = 20). Rang mit 50 % als Meta-Ersatz ohne Meta-Daten.
- Draft-Lage (`ChampSelect.Draft`, pur; Daten `Meta.damage_profiles/0` + Data-Dragon-Tags aus `StaticData.champions/1`):
  Verbündete = gepickte ODER gehoverte Mitspieler. Schadensart: Meta-Profil ab 30 Spielen (≥ 60 % körperlich/magisch,
  sonst gemischt), sonst `info.attack`/`info.magic`. Regeln (Punkte auf den Pick-Score): ≥ 2 Verbündete nur AD (bzw.
  nur AP) und Kandidat AP (bzw. AD) +3; ≥ 3 Verbündete einseitig und Kandidat ebenso −2; ≥ 3 Verbündete ohne Tag
  `Tank` und Kandidat Tank +2; ≥ 3 Verbündete ohne harte Kontrolle (`EnemyTeam.Core.hard_cc_champions/0`) und
  Kandidat mit +2; ≥ 2 Gegner mit Haupt-Tag Tank und Kandidat aus `Draft.tank_shredders/0` +2; ≥ 2 Gegner-Assassinen
  und Kandidat Haupt-Tag Tank/Fighter +1. Summe gedeckelt auf ±4 (Matchup dominiert). Je Regel ein Satz
  („Dein Team hat bisher nur AD-Schaden – Lux bringt Magieschaden (+3)“), angezeigt als „Team: …“ (grün/rot).
- Konter: `Meta.matchups_against/2` gegen den Lane-Gegner → `PickHelper.Core.counters/5` (≥ 50 Spiele, ≥ 52 %,
  ≤ 2 eigene Spiele) ohne gebannte/gepickte/gehoverte und ohne Pool-Champions (Top 6), Draft-Zuschlag auf den Rang
  und als Satz an der Begründung, Top 3; Klick öffnet die Konter-Matchup-Karte.
- Bans: Kandidaten = eigene Lane-Gegner in der Rolle (ab 1 Spiel, max. 12) + Top 10 nach Meta-Pickrate der Rolle
  (`MetaBoard.tier_list/1`, Silber/Gold, auch dünne Zeilen); ohne gebannte/gepickte/gehoverte und den eigenen
  Champion. Bedrohung = 50 − (eigene Bilanz gegen ihn + Meta-Duell des eigenen bzw. der Top 3 des Pools, k = 20,
  ohne Meta 50 % Ersatz). Häufigkeit f = `(n·100 + 20 · Pickrate/2) / (N + 20)` (n = Spiele gegen ihn, N = Spiele in
  der Rolle; halbe Pickrate, weil sie beide Teams zählt; ganz ohne Meta-Daten `n/N`). Bann-Wert = Bedrohung × f / 100
  = erwartete Prozentpunkte Winrate je Spiel; Top 3 mit Satz („Banne Veigar: du 1 von 6 gegen ihn gewonnen, in 9 %
  deiner Mid-Spiele dabei, Meta-Pickrate 7 % · Meta 46,0 % für Ahri“). Meta-Abfragen: je Kandidat ein
  `Meta.matchups_against/2` (gecacht).
- Polling: Übersicht im 5-s-Takt der Live-Kachel (nicht im Spiel), Seite alle 3 s; Vorschläge nur neu, wenn sich
  `ChampSelect.key/1` ändert (Rolle, Hover, Picks, Bans). Keine Riot-Anfragen.
- [ ] Noch nie gegen einen echten League-Client getestet (Feldnamen nach LCU-Doku/Community; Lockfile-Pfad ggf. anpassen).
- [ ] Lane-Gegner nur per Meta-Rolle geraten (Flex-Picks → „unbekannt“) – dann auch keine Konter.
- [ ] Draft-Gewichte/Schwellen und die Listen (Tank-Shredder, harte Kontrolle) geschätzt/kuratiert, nicht an Daten geprüft;
  Gegner-Heiler beeinflussen den Pick nicht (Antwort ist Anti-Heilung im Build); kein „gutes Meta-Duell gegen mehrere
  Gegner“, weil Meta-Duelle nur Lane-Duelle sind.
- [ ] Bann-Häufigkeit: Pickrate/2 als Chance auf den Lane-Gegner ist eine Näherung (Mirror, Flex-Rollen).

**Blind-Pick (`PickHelper.Blind`, pur; Shell `PickHelper.blind/2`; Web `BlindPickComponents`)**
- Solange der Lane-Gegner unbekannt ist: Champion-Auswahl (`Advice.blind`, Abschnitt „Blind-Pick“ über den
  Pick-/Bann-Listen; verschwindet, sobald ein Lane-Gegner erkannt ist) und Pick-Helfer der Erkenntnisse ohne
  gewählten Gegner (Block „Sicherste Blind-Picks“, gewählte Rolle bzw. Hauptrolle, Top 3).
- Gegner-Verteilung: Meta-Pickrate der Rolle (`MetaBoard.tier_list/1`, Top 15 nach dem Ausschluss, auf 1 normiert:
  m) gemischt mit eigenen Begegnungen (n von N Spielen in der Rolle): `p = (n + 20·m) / (N + 20)`; ohne Meta `n/N`,
  ohne eigene Spiele `m`. Ausgeschlossen: gebannte, gepickte Gegner, Mitspieler-Champions, eigener Champion erst
  nach Lock (`ChampSelect.Core.taken/1`; Hover der Gegner sieht die Client-API nicht). Top 15, renormalisiert auf
  100 %. Vorhersage: „Wahrscheinlich gegen dich: Zed 89 %, Wukong 11 %“ + Icon-Leiste (Top 6).
- Kandidaten: 10 meistgespielte eigene Champions der Rolle (ohne nicht wählbare). Duell w = Matchup-Wert des
  Pick-Helfers (eigene Bilanz gegen ihn + Meta-Duell, k = 20, ohne Meta 50 %, Mirror 50 %). E = Σ p·w,
  Streuung = √(Σ p·(w − E)²), Score = E + Comfort, schlechtestes Duell = min w unter Gegnern mit p ≥ 3 %,
  Strafe = 0,4 · max(0, 50 − schlechtestes), Rang „Sicherheit“ = Score − Strafe. Begründung: „Lux: Ø 54 % gegen
  die 2 häufigsten Mid-Gegner, schlechtestes Duell 50 % (gegen Wukong)“ (+ „Comfort ±x“ ab 1 Punkt, Hinweis
  unter 50 % Datenabdeckung). Eigener Hover/Pick: „Mit Ahri: schlimmster wahrscheinlicher Gegner Wukong 44 %, Ø 46 %“
  (auch außerhalb des Pools). Meta-Abfragen: je wahrscheinlichem Gegner ein `Meta.matchups_against/2` (gecacht).
- [ ] Gewichte (k = 20, Top 15, 3 %, Strafe 0,4) geschätzt, nicht an Daten geprüft; Pickrate zählt beide Teams und
  Flex-Rollen voll; keine Draft-Zuschläge (`ChampSelect.Draft`) im Blind-Rang; keine Kandidaten außerhalb des Pools.
**Wie gut ist der Picker? (`PickFeedback`, `PickFeedback.Core`, `PickSnapshotStore`, `PickFeedbackComponent`)**
- Mitschreiben: `ChampSelectState` (Übersicht und Champion-Auswahl) ruft bei jeder Session/neuen Vorschlägen
  `PickFeedback.track/4` (Zustand `PickFeedback.Tracker` im Assign `pick_tracker`). Beim eigenen Lock (und sobald
  Vorschläge angezeigt werden) genau EINE Mitschrift, geschrieben per `Task.start` (die Auswahl wartet nie auf SQLite):
  Zeit, Rolle, Lane-Gegner, eigener Champion, angezeigte Top 5 (Pool-Picks, Konter, Blind-Picks gemischt nach Score,
  je `%{champion, score, kind}`), Rang/Score/Art des Gewählten; eigener Bann (`Session.my_ban`, neu) + die Top 3
  Bann-Vorschläge, die VOR dem Bann zu sehen waren, und dessen Rang. Ohne angezeigte Vorschläge keine Mitschrift.
  Nur Champions und der eigene Spieler, keine Client-Aktionen, keine Riot-Anfragen.
- Dieselbe Auswahl: liegt die letzte Mitschrift < 10 Min. zurück (zweite offene Seite, Neuladen, Dodge/Remake mit
  neuer Auswahl), wird sie ersetzt (`Core.replaces/2`) → eine Zeile je Auswahl.
- Zuordnung beim Lesen (`Core.match/2`, nicht beim Sync: keine zweite Wahrheit, Regeln ohne Migration änderbar):
  gleicher Champion (normalisiert), Spielstart 2 Min. vor bis 12 Min. nach dem Lock, nächstes Paar zuerst, jedes Spiel/
  jede Mitschrift einmal. Remakes werden zugeordnet, aber nicht gewertet.
- Auswertung (`Core.evaluate/2`): Top-1 gefolgt / Top-3 gefolgt / eigener Pick außerhalb (ab 20 Spielen), gefolgte je
  Art und mit/ohne Lane-Gegner (ab 10), Kalibrierung in Score-Buckets < 48 / 48–52 / 52–56 / ≥ 56 % (ab 10) und Urteil
  ab 20 gefolgten Spielen: Ø Score über der Wilson-Obergrenze = „zu optimistisch“, unter der Untergrenze = „zu
  vorsichtig“, sonst „passen“. Darunter „noch zu wenige Spiele (N/20)“. Kurzfazit-Teile `[%{tone, text}]`.
- Anzeige: Abschnitt „Wie gut ist der Picker?“ im Überblick der Erkenntnisse unter dem Pick-Helfer (LiveComponent,
  lädt selbst; bei einem Reiter „Pool“ dorthin verschieben), Zeile „Picker: …“ in der Spielauswertung (ohne Remake).
- [ ] Mitschrift nur, solange Übersicht oder Champion-Auswahl offen ist; Lock erst beim nächsten 3-/5-s-Poll gesehen.
- [ ] Fenster (10 Min. Ersetzen, −2/+12 Min. Zuordnen) geschätzt, nicht gegen einen echten Client geprüft.
- [ ] Erst nach ~20 Spielen aussagekräftig; Bann-Auswertung nur als Zähler (empfohlen ja/nein), ohne Winrate.

**Spielauswertung (`PostGame`, `PostGame.Core`, `GameReviewLive`, `PostGameComponents`)**
- `PostGame.latest_review/1` (jüngstes Spiel ohne Remake) und `review/2`; lädt nur lokal (Spiele, Timeline,
  Roh-Match, `LaneStore`, `BuildStore`, `Meta`, Data Dragon) – keine Riot-Anfragen. Lane-Phase und Build des
  Spiels werden bei Bedarf aus Timeline/Roh-Match abgeleitet, aber nicht gespeichert.
- Fallback-Kaskade je Zeile: Gold/CS/XP-Vorsprung @10/@15 → Meta-Matchup (≥ 20 Spiele mit Timeline bis zur
  Minute) → eigene Spiele mit dem Champion gegen diesen Gegner (≥ 3) → eigene Spiele mit dem Champion in der
  Rolle (≥ 5); KDA → Meta-Champion (Rolle, gegen alle, nicht `low_sample?`) → eigene (≥ 5); CS @10/@15 und
  Tode vor Min. 15 → nur eigene (≥ 5). Eigene = die letzten 20 älteren Spiele ohne Remake. Die Meta hat keine
  Lane-Diffs „gegen alle“ und keine absoluten CS – darum fehlen diese Stufen.
- Schwellen (Modulattribute in `PostGame.Core`): Gold 250/400, CS-Diff 5/8, XP 250/400 (@10/@15), CS 8/12,
  Tode vor 15: 1, KDA: 1. Hinweise: schlechte Zeilen + Build-Abweichung (Kern 1,2, Rune 1,0) nach Abweichung /
  Schwelle, max. 3; bei < 3 die stärkste gute Zeile als Stärke. Build-Vergleich: eigene ersten 3 fertigen Items
  (Menge) bzw. Keystone vs. häufigste Meta-Wahl (≥ 20 Spiele; gegen den Gegner, wenn dessen Quelle nicht dünn ist).
- Übersicht: Kachel lädt nach jedem abgeschlossenen Sync neu. Live-Kachel erkennt Spielende (`:in_game` → anders)
  und stößt nach `:post_game, sync_delay_ms` (Default 2 min, Test 0) genau EINEN Sync an (`Sync.sync_now/1`).
- [ ] Schwellen geschätzt, nicht mit echten Spielen kalibriert; Tode/KDA nicht auf die Spieldauer normiert.
- [ ] Sync nach Spielende nur, solange die Übersicht offen ist; liefert Riot das Match noch nicht, kommt es erst mit
  dem nächsten Auto-Sync.
- [ ] CS @10/@15 nur mit bereits abgeleiteten Lane-Spielen (`LaneStore`, z. B. nach Besuch der Lane-Seite).

**Trainingsziele (`Goals`, `Goals.Core`, `GoalsStore`, `GoalsLive`, `GoalsComponents`)**
- Zieltypen pur in `Goals.Core.kinds/0` (neuer Typ = Eintrag + Klausel in `facts/3`/`evaluate/2`). Datenquellen:
  CS/Min, Tode, Vision/Min, Kill-Beteiligung aus dem `PlayerGame`; Goldvorsprung @15 aus `gold_diff_at_15`
  (sonst Lane-Phase); CS @10 und „kein Tod vor Min. X“ (X ≤ 15) aus der Lane-Phase (`LaneStore`, fehlende
  einmalig aus der Timeline abgeleitet, nicht gespeichert); Kontrollwards aus dem Roh-Match
  (`visionWardsBoughtInGame`). Fehlen Daten → „nicht messbar“ (zählt weder in Quote noch Serie).
- Ein Ziel gilt ab `created_at` (nur Spiele danach, max. 100); „rückwirkend“ nimmt die 20 passenden Spiele davor
  dazu (blasser in der Leiste, „Ausgangswert“). Werte werden vor dem Vergleich auf die Anzeige-Stellen gerundet.
- Trend: Quote der letzten 10 messbaren vs. der 10 davor (je ≥ 5), ±10 Punkte. Verlauf: gleitende Quote über 5 Spiele.
- Spielauswertung zeigt alle aktiven Ziele, die für Champion/Rolle des Spiels gelten (unabhängig vom Anlegedatum).
- [ ] CS @10 / „kein Tod vor X“ nur für Spiele mit Lane-Gegner (wie die Lane-Seite); Spiele ohne → nicht messbar.
- [ ] Kein Push/Hinweis bei erreichter Serie; Zieltyp eines bestehenden Ziels nicht änderbar (neues Ziel anlegen).

**Live-Spiel**
- [ ] Noch nie gegen ein echtes laufendes Spiel getestet.
- [ ] Spielzeit läuft nicht live weiter (optional JS-Hook).
- [ ] Lane-Gegner nur per Heuristik (Smite bzw. häufigster Gegner aus der Historie) – Spectator liefert keine Positionen.
- [x] Matchup-Karte (`Matchups`): `meta` = Meta-Werte des Duells (Silber/Gold) + mit den eigenen gemischt, Meta-Tipp.

**Live-Begleiter (`LiveCompanion`, `LiveCompanion.Core`, `LiveCompanionLoader`, `LiveScreenLive`)**
- Kein eigenes Polling: `LiveCompanionLoader` hängt an `:live_snapshot_updated` des `ItemAdvicePoller`
  (vor `EnemyTeamLoader`, reicht die Nachricht weiter). Item-Vergleich bei jedem Snapshot (Live-Client +
  gecachte Data-Dragon-Items), Spickzettel nur bei neuem {Champion, Rolle, Gegner} (`Matchups.card/3`,
  `Meta.matchup/3`, `Meta.builds/3` – alles lokal, keine Riot-Anfragen).
- Lane-Gegner: gleiche `position` laut Client, sonst Heuristik des Spectator-Spiels (`Matchups.default_opponent/1`);
  auf dem Zweitbildschirm (ohne Spectator) nur die Client-Rolle.
- Item-Vergleich: fertige Items wie `Builds.Core.finished_items/2`, Item-Wert = Summe der Gesamtpreise im Inventar.
  Vorteil ab +1.000 g Item-Wert oder +1 fertiges Item und +500 g (Nachteil spiegelbildlich); Level-Unterschied
  plus Hinweis, wenn genau einer Level 6/11/16 erreicht hat. Schwellen in `LiveCompanion.Core`.
- Spickzettel-Phase: ≥ 30 Meta-Spiele im Duell und ≥ 20 mit Timeline bis @15 (sonst @10); Gold-Diff ±250 und
  Winrate 52/48 % → früh stark/verliert spät (`:early`), skaliert (`:late`), `:strong`, `:hard`, `:even`, sonst
  „zu wenige Daten“. Eigene Bilanz ab 3 Spielen aussagekräftig. Build: bester 3er-Kern/Keystone nach Winrate
  gegen den Gegner (≥ 15 Spiele), sonst allgemein (≥ 30), Herkunft wird angezeigt.
- Zweitbildschirm: Layout `Layouts.screen` (ohne `nav_bar`, gewählt per `layout:` im `mount`), Spieler muss
  getrackt sein (PUUID lokal über `find_tracked_player`), Poll 3 s im Spiel / 5 s beim Warten. Wake-Lock-Hook
  `WakeLock` in `assets/js/app.js` (erneuert bei `visibilitychange`, ohne Unterstützung still).
- **Handy-Zugriff:** Der Dev-Server lauscht nur auf `127.0.0.1` (`config/dev.exs`, `http: [ip: {127, 0, 0, 1}, port: 4000]`).
  Fürs Handy im WLAN: dort `ip: {0, 0, 0, 0}` setzen, Server neu starten, in der Windows-Firewall eingehend
  TCP 4000 nur für „Privat“-Netzwerke erlauben, am Handy `http://<IP-des-PCs>:4000/summoners/…/live/screen`
  öffnen (`ipconfig` → IPv4). `check_origin: false` steht in dev schon. **Folgen:** die App hat keinen Login –
  jeder im selben Netz kann alles sehen und auslösen (Syncs/Backfill mit deinem Riot-Key, Crawler pausieren),
  dazu in dev `/dev/dashboard` (LiveDashboard: Prozesse, Konfiguration) und Fehlerseiten mit Stacktraces.
  Nur im eigenen Heimnetz, nie in öffentlichen WLANs; danach wieder auf `127.0.0.1` stellen.
- [ ] Wake-Lock braucht einen sicheren Kontext (HTTPS oder `localhost`) – über `http://<LAN-IP>` greift er
  nicht; dann Bildschirm-Timeout am Handy hochstellen oder HTTPS (`mix phx.gen.cert` + `https:`-Config).
- [ ] Noch nie gegen ein echtes Spiel getestet; Item-Wert ignoriert Gold im Beutel des Gegners (nicht sichtbar).
- [ ] Ohne Client-Rollen bleibt der Zweitbildschirm ohne Lane-Gegner (kein Spectator-Fallback, um Riot-Anfragen zu sparen).

**Nächstes Item (Live Client Data API)**
- **Eine Entscheidung „Kauf jetzt“** (`ItemAdvice.Decision`, pur, `Advice.decision` = `ItemAdvice.BuyNow`) statt zwei
  konkurrierender Listen: Kandidaten = Kaufpfad-Item (`next_item`) + situative Empfehlungen. Normalfall: Standard
  gewinnt, stärkste Antwort als „danach“ („Klinge der Unendlichkeit (dein Standard, 77 % in 22 Spielen) – danach
  Merkurs Krummsäbel gegen viel harte Kontrolle von Warwick und Lux.“). Eine Antwort (mind. „Empfohlen“) rückt nur bei
  **akuter Lage** vor („Statt … zuerst …: Warwick und Lux haben zusammen 9 Kills, du bist 4× gestorben.“): Quellen der
  Bedrohung (die in der Empfehlung genannten Gegner) zusammen ≥ 8 Kills (und ≥ ihre Tode + 3), einer allein ≥ 5 Kills
  (≥ Tode + 3), ≥ 2 Level oder ≥ 1.500 Gold Item-Wert vor dir; bei Defensiv-/Antwort-Items (Anti-Heilung, Burst,
  Rüstung, MR, Kontrolle) auch ≥ 4 eigene Tode. Außerdem gewinnt die Antwort, wenn der Standard zu unsicher ist
  (`:tentative` mit < 3 Spielen) oder fehlt. Schwellen als Modulattribute in `ItemAdvice.Decision`.
- **Stufen-Deckel:** vor dem 2. Kern-Item (fertige Items ohne Stiefel) sind Defensiv-/Antwort-Items höchstens
  „Empfohlen“, außer bei akuter Lage (dann bleibt „Sehr stark empfohlen“). `Advice.situational` trägt die gedeckelte
  Stufe, `Situational.recommend/2` weiter die rohe.
- **Plan** (`BuyNow.plan`, 2–3 `PlanStep`s): gewähltes Item → „danach“ → Standard-Folge-Item (`Advice.follow_up`,
  gleiche Auswertung mit `next_item` als eigenem Item) → übrige Antworten; ohne Besessenes, Doppelte, zweites
  Anti-Heil-Item, zweite Stiefel und Items, die Komponente eines anderen Plan-Items sind.
- **Teilkauf** (`BuyNow.purchase_line`) aus dem Kaufpfad des gewählten Items: „Du hast 1.300 Gold – kauf jetzt
  Explosionszauberstab für 850 Gold.“ / „… komplett für …“ / „Noch 2.296 Gold bis Klinge der Unendlichkeit.“
- Anzeige (`ItemAdviceComponents.buy_now/1`, `plan_bar/1`): Live-Seite oben „Kauf jetzt“ (rot umrandet bei akuter
  Lage), darunter aufklappbar „Kaufpfad im Detail“ (Begründungen, Alternativen, Komponenten) und „Weitere Antworten auf
  das Gegnerteam“ (situative Liste ohne das gewählte Item + pauschale Hinweise); Zweitbildschirm groß + bis zu 2 weitere
  Antworten; Übersicht-Kachel nur „Kauf jetzt“ + Plan.
- Situativ (`ItemAdvice.Situational`, `Advice.situational`): bis zu 3 Items gegen genau dieses Gegnerteam mit
  Begründung und Champion-Icons.
- Bedrohungsprofil je Gegner (nur Tab-Infos): Schadensart (wie Hinweise), Data-Dragon-Klassen, Heilung (Kit-Liste
  `ItemAdvice.Core.healing_champions/0` bzw. Lebensraub-Items), harte Kontrolle (`EnemyTeam.Core.hard_cc_champions/0`),
  Burst (Assassine 1,0, Haupttag Mage + magisch 0,7), Rüstung/MR/Leben aus Items (`stats` aus `item.json`, neu im
  Item-Katalog), Gefährlichkeit = `EnemyTeam.Core.strength/2` / Gegner-Ø (0,5–2,0).
- Bedarfe 0–1 (Anti-Heilung, Rüstung, MR, Rüstungs-/Magiedurchdringung, Prozent-Leben-Schaden, Kontrolle, Burst) ×
  Gewicht (`need_weights/0`) × Item-Wirkung (Tags/Stats + gepflegte `curated_effects/0`: Schwere Wunden, Stasis,
  Zauberschild, Reinigen, Prozent-Durchdringung, Schilde, Merkurs Schuhe/Stahlkappen) × Klassen-Passung; Bonus
  Meta-Anteil (+0,2 × Anteil), selbst schon gebaut (+0,1), Kauffortschritt (+0,1). Ab Score 0,3, je Haupt-Bedarf ein
  Item, zweitwichtigster Bedarf als Zusatz („Dazu schwere Wunden gegen …“). Formeln/Schwellen in der Moduldoku.
- Pauschale Hinweise bleiben, außer sie doppeln eine Empfehlung (gleiches Item bzw. ohne Item gleicher Bedarf).
- Anzeige überall Bild links, rechts Name, Stufe, Begründung. Kaufpfad-Item mit Begründung `Advice.next_reasons`
  (rein im Core: Anteil + Winrate eigene/Meta inkl. Ligen/Lane-Gegner, nächster Schritt des Kaufpfads in häufigster
  Reihenfolge, eigene Komponenten + Restgold, „Passt auch zum Gegnerteam: …“) und `next_tier` („Standard-Kauf“ /
  „Wenige Daten“). Situative Stufe `Recommendation.tier` (`Situational.tier/2`): „Sehr stark empfohlen“ (Score ≥ 1,0
  und Haupt-Bedarf ≥ 0,75), „Empfohlen“ (Score ≥ 0,55), sonst „Kann man machen“. Zweitbildschirm: erste Begründung.
- [ ] Gewichte/Schwellen (auch Stufen) geschätzt, nicht mit echten Spielen kalibriert; gepflegte Item-IDs (z. B. Merkurs Krummsäbel 3139,
  Leerenstab 3135) können sich mit Patches ändern – unbekannte IDs fallen einfach weg.
- [ ] Rüstung/MR der Gegner nur aus Items (Grundwerte/Level fehlen); Letalität zählt nur schwach als Durchdringung.
- [ ] Ohne Data-Dragon-Profil (neuer Champion im Fake/alte Version) keine Klasse → kein Burst/Tank, Schadensart unbekannt.
- [ ] Noch nie gegen einen echten League-Client getestet (Feldnamen nach Riot-Doku/Brief).
- [ ] Kaufreihenfolge kennt der Client nicht → eigene fertige Items werden als Menge verglichen.
- [ ] Heuristiken (Heiler-Liste, 70-%-Schadensschwelle, Vorschlags-Items je Klasse) stehen in `ItemAdvice.Core`.
- [ ] „Kauf jetzt“: Schwellen der akuten Lage geschätzt; eigene Tode nur gegen eine feste Schwelle (der Ø eigener
  Tode zu dieser Spielminute ist im Live-Pfad nicht geladen, `DeathStore` wäre die Quelle); Kills nicht nach
  Spielzeit normiert. Exklusive Item-Gruppen nur Anti-Heilung/Stiefel/Komponenten – Data Dragon liefert keine
  Unique-Gruppen.

**Gegner-Team auf einen Blick**
- Schadensprofil je Champion = Ø Anteil körperlich/magisch/echt je Spiel aus ALLEN gespeicherten Solo/Duo-Spielen
  (`MatchStore.participant_damage/1`, SQLite `json_each` über `matches.raw_match`, ~1 s bei ~800 Matches);
  gecacht in `:persistent_term`, neu berechnet, sobald sich `MatchStore.count_matches/1` ändert. Unter 5 Spielen
  Schätzung aus Data Dragon `info.attack`/`info.magic`. `ItemAdvice` nutzt dieselben Profile für Rüstung/MR.
- Kein eigenes Polling: `ItemAdvicePoller` legt den Snapshot in `:live_snapshot` ab und meldet `:live_snapshot_updated`,
  `EnemyTeamLoader` rechnet daraufhin neu. Ohne Live-Client nur Schadensprofil und Bedrohungen.
- Konstanten/Schwellen (CC- und Unsichtbarkeits-Listen, Stärke-Formel, 125 %/75 %) in `EnemyTeam.Core`.
- [ ] Noch nie gegen ein echtes Spiel getestet; Gegner ohne bekannte Champion-ID (neuer Champion, alte Data-Dragon-Version)
  bekommen keine Live-Werte (Zuordnung Spectator ↔ Live Client über ID bzw. Namen).
- [x] Schadensprofile bevorzugt aus der Meta (ab 30 Meta-Spielen), `Report.meta` nennt die Patches.

**Rangverlauf**
- [ ] Startet erst jetzt (Riot hat keine historischen LP).
- [ ] Lädt nach jeder Sync-Statusmeldung `:idle`/`:error` neu (mehr Abfragen als nötig).
- [ ] Zeiten in UTC.

**Meta-Lesen und Mischen (`Meta`, `Meta.Read.Core`, `Meta.Blend.Core`)**
- Lese-API für alle Features: `Meta.champion/2` (+ `champion_strength/2`), `matchup/3`, `matchups_against/2`
  (alle Duelle gegen einen Champion in einer Rolle), `builds/3`,
  `damage_profiles/0`. Silber+Gold zusammen; Patch-Regel je Objekt (aktueller Patch, darunter
  50/30/30 Spiele für Champion/Matchup/Builds → plus voriger), `source` nennt Patches und Spielzahl.
- Mischen eigene ↔ Meta: `(eigene_siege + 20 · meta_rate) / (eigene_spiele + 20)` (Ø-Diffs analog).
- Cache: ETS (`Meta.Cache`), 5 min (`:meta_cache_ttl_ms`); Lesefehler → „keine Daten“.
- Eingebunden: Matchup-Karte, Gegner-Team (Schadensprofile), Nächstes Item (Meta-Kernpfade bei
  dünnen eigenen Daten, `basis: :meta`), Gegner-Steckbrief (Stärke im Patch), Builds-Seite (Spalte
  „Meta“ + häufigste Meta-Wahl je Abschnitt).
- [ ] Noch nie mit echten Crawler-Daten (`MetaStoreEcto`) gelaufen; Schwellen (k = 20, 52/48 %,
  ±10 Punkte für den Matchup-Tipp) sind geschätzt.

**Patch-Vergleich (`PatchDiff`, `PatchDiff.Core`, `PatchDiffComponents`)**
- Aktueller vs. voriger Patch (Silber + Gold) je Champion/Rolle: Winrate (+ 95-%-Wilson-Intervall), Pick-Rate, KDA,
  Top-Wahl je Patch für Kern (nur 3 Items), erstes Item, Keystone, und die 3 Lane-Duelle mit der größten
  Winrate-Änderung. Übersicht: Kachel für `Dashboard.Core.top_champions/2` des Standardspielers (Link
  `/meta/:champion?role=…#meta-patch-diff`); Meta-Champion-Seite: Abschnitt „Änderung zum Vorpatch“ (Rolle aus der URL).
- Signifikanz: beide Patches ≥ 30 Spiele (Duelle ≥ 20) und `|p₁ − p₂| > 1,96 · √(p₁(1−p₁)/n₁ + p₂(1−p₂)/n₂)` → ▲/▼,
  sonst „≈“ bzw. „zu wenige Daten“. „Neu beliebt“, wenn beide Patches ≥ 20 Spiele der Build-Art haben und die Top-Wahl wechselt.
  „Neuer Patch“ bei < 300 gezählten Spielen im aktuellen Patch (die Patch-Übersicht kennt kein Datum).
- Nur `MetaStore`-Lesen, keine Riot-Anfragen; Cache in `Meta.Cache` (TTL `:meta_cache_ttl_ms`, auch `patch_summary`).
- [ ] Schwellen geschätzt; keine Korrektur für Mehrfachvergleiche (3 Duelle, mehrere Champions).
- [ ] Liga-Filter der Meta-Seite wirkt nicht auf den Abschnitt (immer Silber + Gold).

**Builds**
- [ ] Auswahl (Champion/Gegner) steht nicht in der URL.
- [ ] Ableitung beim Seitenaufruf statt beim Sync; Spiele ohne gespeichertes Roh-Match werden bei jedem Aufruf erneut versucht.
- Definition „fertiges Item“: baut in nichts weiter, kaufbar, ≥ 2000 Gold, auf Map 11, kein
  Verbrauchs-/Trinket-/Ornn-Item (Stiefel zählen nicht).

**Lane-Phase**
- [ ] Minikarte nimmt 15000 als Kartengröße an.
- [ ] Kartenbild nutzt die konfigurierte Data-Dragon-Version statt des Patches des Spiels.
- Tipps-Schwellen stehen im Core (`LaneDetails.Core`).

**Riot-Anfragekontingent / Sync**
- [ ] Stundenwert ist hochgerechnet (Dev-Key hat kein echtes Stundenlimit); Zähler beginnt bei jedem Serverstart neu.
- [ ] Sync-Panel zeigt teils „gespeichert / Ziel“ mit Ziel < gespeichert (z. B. „200 / 100“) – noch nicht untersucht.

**Meta-Crawler: Planer (`MetaCrawl.Planner` + `.Core`)**
- `plan/1` ≤ 5 Riot-Anfragen: bei < 5 fälligen breiten Spielern eine Ranglisten-Seite (`league_entries_by_tier/4`,
  Silber IV … Gold I reihum, Cursor `"ladder"`), dann bis zu 4 Spieler: Match-IDs (Solo/Duo, ≤ 20, letzte 14 Tage).
- Gezielt = gelernte Spieler-Priorität ≥ 60 (Mid/Top +10, Pool-Champion +10, sonst −10 pro ausgewertetem Spiel).
  Anteil `pool_share` über Kontingente (Zähler `"mix"`), alle Jobs Priorität 50 → Runner arbeitet FIFO, nichts verhungert.
- Champion-Pool = Top 10 eigene Mid/Top-Champions der getrackten Spieler + Top 15 Lane-Gegner (Cache `"pool"`, 1 h).
- [ ] Am Anfang sind alle Spieler unbekannt (breit); gezielte entstehen erst durch `feedback/3` → der gezielte Anteil
  erreicht `pool_share` erst nach den ersten ausgewerteten Spielen. Neuer Abruf: gezielt nach 24 h, breit nach 72 h.

**Meta-Crawler (Runner)**
- `MetaCrawl.Runner` (unter `MetaCrawl.Supervisor`, nur bei `:meta_crawl, enabled: true`) arbeitet die Warteschlange
  (`CrawlStore`, SQLite: `CrawlStoreEcto`) mit Rate-Limiter-Priorität `:background` ab: < 20 offen → `Planner.plan/1`,
  dann je Schritt ein Spiel (Match + Timeline → `Meta.Ingest` → `finish_match` → `Planner.feedback/3`).
  Regeln (Wartezeiten, Backoff, Job-Status) in `MetaCrawl.Runner.Core`; Pause dauerhaft im `CrawlStore` (`"runner"`).
- Tempo: bei 70 % Hintergrundanteil von 100 Anfragen/2 min ≈ 2100 Anfragen/h, 2 je Spiel → ≲ 1000 Spiele/h
  (minus Planner-Anfragen und eigene Syncs/Profilseite).
- [ ] Riot liefert über den Port kein Retry-After → nach 429 feste Pause (2 min) zusätzlich zur Sperre im Decorator.
- [ ] `matches_last_hour` zählt nur gezählte (`:done`) Spiele und beginnt bei jedem Serverstart neu.

**Riot-Key**
- [ ] Dev-Key muss alle 24 h im Developer-Portal neu erzeugt werden; dauerhaft: „Personal API Key“ im Riot Developer Portal beantragen.

**Meta-Ansicht (`MetaBoard`, `MetaLive`)**
- Schwellen in `MetaBoard.Core`: Tierliste ab 20 Spielen (darunter „wenige Daten“, einblendbar), Matchups/Builds
  ab 10; vorigen Patch dazu bei < 300 gezählten Spielen (Übersicht) bzw. < 50 Spielen des Champions (Detail).
- „Dein Pool“ = Champions mit ≥ 3 Mid/Top-Spielen der getrackten Spieler mit Auto-Sync (sonst der mit den meisten Spielen).
- [ ] Tabellen laden bei neuen Crawler-Daten höchstens alle 30 s neu; Pool nur beim Seitenaufruf.

**Meta-Auswertung (Ingest)**
- `Meta.Ingest.ingest/3` → `Meta.Extract.Core` (nutzt `Matches.Core`, `Builds.Core`, `EnemyTeam.Core.damage_profiles/1`)
  → `MetaStore` (`MetaStoreEcto`: eine Transaktion, Upsert `zähler = zähler + excluded.zähler`).
  Je Spiel 10 Champion-, 10 Matchup- und ~70 Build-Zeilen; Core ~7 ms (p95 ~20 ms), Ecto ~8–13 ms je Spiel.
- Lane-Duell nur, wenn beidseitig eindeutig (doppelt besetzte Position → kein Duell, keine Gegner-Builds).
- `:core` enthält auch Kerne mit 1–2 fertigen Items (Vertrag „bis zu 3“); Leser filtern ggf. auf 3.
- Ohne ladbaren Item-Katalog (Data Dragon) → `{:error, :no_item_data}`, Spiel wird nicht gezählt.
- [ ] Größe geschätzt (nicht gemessen): nach ~20.000 Spielen grob 50–100 MB, v. a. `meta_build_stats`.

**Meta-Bereinigung (`MetaRetention`, `.Core`, `.Worker`)**
- Stündlich (`MetaRetention.Worker` unter `MetaCrawl.Supervisor`, erster Lauf 2 min nach Start;
  Config `:meta_retention, enabled, keep_patches: 2, finished_jobs_days: 7, interval_ms`, im Test aus):
  alle Patches außer den 2 numerisch neuesten werden aus allen Meta-Tabellen gelöscht
  (`MetaStore.delete_patches/1`, je 10.000 Zeilen pro DELETE, Match-IDs zuletzt). `meta_seen_matches`
  hatte schon eine Patch-Spalte → keine Migration.
- Warteschlange (`CrawlStore.prune_finished/1`): `:done` nach 7 Tagen (Duplikate fängt danach
  `meta_seen_matches` über den Planer ab), `:skipped`/`:failed` erst nach 15 Tagen – sie stehen nicht im
  `MetaStore`, und der Planer sucht Spiele der letzten 14 Tage; früher gelöscht würden sie neu geladen.
- Letzter Lauf im `CrawlStore` (`"retention"`); PubSub `{:meta_retention, %Storage{}}` (Thema `meta_retention`).
  Anzeige: Übersicht (Kachel „Daten & Crawler“) und Crawler-Panel auf `/meta` (dort mit Zeilen je Tabelle):
  „Datenbank 84 MB · Meta 2 Patches · letzte Bereinigung vor 12 Min.“ (`MetaStore.storage/0`: Datei + `-wal` + `-shm`).
- Kein `VACUUM`: Die DB läuft mit `auto_vacuum = none` (ecto_sqlite3-Default) und WAL. Gelöschte Seiten
  landen in der Freiliste und werden von neuen Meta-Zeilen wiederverwendet → die Datei wächst nach dem ersten
  Patchwechsel kaum noch, schrumpft aber nicht. `VACUUM` würde die DB komplett neu schreiben und
  alle Schreiber (Crawler, Sync) blockieren; `incremental_vacuum` wirkt erst nach Umstellung auf
  `auto_vacuum = incremental`, und die geht nur mit einem einmaligen `VACUUM`.
- [ ] Spiele vom Ende des gelöschten Patches können noch im 14-Tage-Fenster des Planers liegen und werden dann
  ggf. erneut geladen und gezählt (landen im alten Patch und fliegen beim nächsten Lauf wieder raus).
- [ ] Datei schrumpft nie; wer Platz zurück will: Server stoppen, `sqlite3 elixir_lol_code_dev.db "VACUUM;"`.
- [ ] `-wal` kann nach einem großen Löschlauf groß bleiben (kein `journal_size_limit` gesetzt).
- [ ] Anzeige aktualisiert sich nur beim Seitenaufruf und nach jeder Bereinigung (stündlich).

**Einstellungen (`Settings`, `Settings.AppCore`, `Settings.LogCore`, `Settings.LogFilter`, `SettingsLive`)**
- Gespeichert im `SettingsStore` (`app_settings`): `"log_categories"` (Schalter) und `"app"` (nur
  Abweichungen von der Config; die Config bleibt Standard/Fallback, gemerkt beim ersten `Settings.apply/0`).
  `Settings` ist ein Supervisor-Kind direkt nach den Migrationen und lädt beim Start alles.
- Wirkweg App-Einstellungen: `Application.put_env` für `:dashboard` (Standardspieler),
  `ChampSelectHttp, lockfile_path`, `:meta_crawl` (`tiers`, `pool_share`; Planner liest je Aufruf),
  `:meta_retention` (`keep_patches`), `:post_game` (`enabled`, `sync_delay_ms`); dazu
  `RateLimiter.set_background_share/2` und `Sync.AutoScheduler.set_interval/2` (laufende Prozesse).
  Crawler „läuft“ = vorhandener Pause-Zustand (`MetaCrawl.pause/resume`, dauerhaft im `CrawlStore`).
- Server-Ausgaben: primärer `:logger`-Filter, nur in dev (`config :elixir_lol_code, :log_filter, enabled: true`
  in `config/dev.exs`; test/prod unverändert). Zuordnung über `mfa`-Modul (ganze Segmente): SQL = `Ecto.*`,
  `DBConnection.*`, `Exqlite.*`; HTTP = `Phoenix.Logger`, `Phoenix.LiveReloader/CodeReloader/Endpoint`, `Plug.*`,
  `Bandit.*`; LiveView = `Phoenix.LiveView.*`; Riot = `RiotHttp`, `RiotRateLimited`, `RateLimiter`, `RateLimit.*`,
  `Req.*`, `Finch.*`, `Mint.*`; Sync & Crawler = `Sync*`, `MetaCrawl*`, `Meta(.*)`, `MetaRetention*`; Rest = Sonstige.
  `:warning` und schwerer immer. Zustand in `:persistent_term`. `RiotHttp` loggt jede Anfrage auf `:debug`,
  Req-Wiederholungen auf `:info` (vorher `:warning`).
- [ ] Auto-Sync-Intervall greift nur, wenn der Scheduler beim Start lief (Config-Intervall nicht `nil`).
- [ ] Hintergrundanteil wirkt nur im Rate-Limiter; die Anzeige „Anfragen/Stunde“ rechnet mit dem neuen Wert erst ab Änderung.

**Feature-Ideen**
- [ ] Spielervergleich/Duo-Analyse: zwei Profile nebeneinander, gemeinsame Spiele, Champion-Kombis.

## 5. Arbeitsweise

Siehe `CLAUDE.md`: FC/IS strikt, Tests im selben Commit wie der Code, Agents in eigenen Worktrees,
lineare Historie mit einem `--no-ff`-Merge pro Feature-Branch (`git log --first-parent --oneline main`
zeigt je Feature einen Merge). Remote: <https://github.com/kaaninho/lol-guide>.
