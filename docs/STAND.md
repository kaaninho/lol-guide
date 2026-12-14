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
| Suche | `/` | Riot-ID + Plattform |
| Profil | `…` | Rang, letzte 20 Spiele, Sync-Panel (Auto-/Manuell-Sync, Backfill bis 1000 Solo/Duo-Spiele inkl. Timeline), Riot-Anfragekontingent pro Stunde, Rangverlauf |
| Erkenntnisse | `…/insights` | Champion-Pool, Matchups, Pick-Helfer, Tageszeit/Wochentag, Tilt, Sessions, Lane-Phase-Kennzahlen, Objectives, Trend (Details: README) |
| Lane-Phase | `…/lane` | Minute 1–15 je Champion/Matchup: Ø-Diff-Kurven Gold/CS/XP, Tode nach Minute, Minikarte, Tipps |
| Builds | `…/builds` | Item-Kerne, Runen, Beschwörerzauber, Skill-Reihenfolge mit Winrate je Champion/Gegner |
| Live-Spiel | `…/live` | laufendes Spiel (Spectator), Lane-Gegner per Heuristik; „Nächstes Item“ live aus dem League-Client auf diesem PC; Matchup-Karte „Dein Matchup“ aus der eigenen Historie (Gegner per Klick wählbar) |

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
| `BuildStore` | `BuildStoreEcto` | `BuildStoreMemory` |
| `GameData` (Data Dragon) | `DDragonHttp` | `GameDataFake` |
| `LiveClient` (Live Client Data API, `https://127.0.0.1:2999`) | `LiveClientHttp` | `LiveClientFake` |

- **Shells:** `Profiles`, `Sync` (`Sync.Supervisor`, `Worker`, `Runner`, `AutoScheduler`), `Insights`,
  `RankHistory`, `LaneDetails`, `Builds`, `LiveGame`, `LiveClient`, `ItemAdvice`, `Matchups`, `Champions`, `StaticData`; dazu `RateLimiter`
  (GenServer, Core in `RateLimit.Core`/`RateLimit.Budget`).
- **Contract-Tests** für Store-Ports: `test/support/*_contract.ex` (laufen gegen Ecto- und Memory-Adapter).
- **Konfig** (`config/config.exs`, Test-Overrides in `config/test.exs`): Adapter-Schlüssel `:riot_api`,
  `:riot_api_inner`, `:match_store`, `:rank_history_store`, `:lane_store`, `:build_store`, `:game_data`, `:live_client`;
  `ElixirLolCode.RateLimiter` (`limits`, `background_share: 0.7`); `:auto_sync_interval_ms` (15 min, Test: `nil`);
  `:ddragon_version` (Fallback); `:riot_api_key` aus `RIOT_API_KEY` (`config/runtime.exs`).

## 4. Offene Punkte / Ideen

**Live-Spiel**
- [ ] Noch nie gegen ein echtes laufendes Spiel getestet.
- [ ] Spielzeit läuft nicht live weiter (optional JS-Hook).
- [ ] Lane-Gegner nur per Heuristik (Smite bzw. häufigster Gegner aus der Historie) – Spectator liefert keine Positionen.
- [ ] Matchup-Karte (`Matchups`): Feld `meta` für globale Matchup-Werte reserviert, noch ohne Datenquelle.

**Nächstes Item (Live Client Data API)**
- [ ] Noch nie gegen einen echten League-Client getestet (Feldnamen nach Riot-Doku/Brief).
- [ ] Kaufreihenfolge kennt der Client nicht → eigene fertige Items werden als Menge verglichen.
- [ ] Heuristiken (Heiler-Liste, 70-%-Schadensschwelle, Vorschlags-Items je Klasse) stehen in `ItemAdvice.Core`.

**Rangverlauf**
- [ ] Startet erst jetzt (Riot hat keine historischen LP).
- [ ] Lädt nach jeder Sync-Statusmeldung `:idle`/`:error` neu (mehr Abfragen als nötig).
- [ ] Zeiten in UTC.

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

**Riot-Key**
- [ ] Dev-Key muss alle 24 h im Developer-Portal neu erzeugt werden; dauerhaft: „Personal API Key“ im Riot Developer Portal beantragen.

**Feature-Ideen**
- [ ] Spielervergleich/Duo-Analyse: zwei Profile nebeneinander, gemeinsame Spiele, Champion-Kombis.

## 5. Arbeitsweise

Siehe `CLAUDE.md`: FC/IS strikt, Tests im selben Commit wie der Code, Agents in eigenen Worktrees,
lineare Historie mit einem `--no-ff`-Merge pro Feature-Branch (`git log --first-parent --oneline main`
zeigt je Feature einen Merge). Remote: <https://github.com/kaaninho/lol-guide>.
