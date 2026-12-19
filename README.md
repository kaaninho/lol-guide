# ElixirLolCode

League-of-Legends-Stats und -Insights als Phoenix-LiveView-App: Riot-ID suchen, Profil ansehen und aus der
gespeicherten Ranked-Solo/Duo-Historie konkrete Hinweise ableiten – welcher Champ gegen welchen Lane-Gegner,
wann man besser aufhört, wo die Lane-Phase kippt.

**Stack:** Elixir 1.20 / OTP 29 · Phoenix 1.8 · LiveView 1.2 · SQLite (Ecto) · Req · Tailwind

**Aktueller Stand, offene Punkte, Einrichtung auf neuem Rechner:** [`docs/STAND.md`](docs/STAND.md)

## Features

- **Profil** (`/summoners/:platform/:riot_id`): Rang und die letzten 20 Matches, live von der Riot-API.
- **Match-Speicher:** Jeder gesuchte Spieler wird getrackt. Seine Solo/Duo-Matches (Queue 420) landen in
  SQLite – rohes Match- und Timeline-JSON, alle 10 Teilnehmer. Backfill bis zu 1000 Matches.
- **Sync:** manuell per Button, optional automatisch im Hintergrund alle 15 min (pro Spieler schaltbar).
- **Rate-Limiting:** app-weit, 20 Requests/s und 100 Requests/2 min.
- **Insights** (`/summoners/:platform/:riot_id/insights`):

| Bereich | Inhalt |
|---|---|
| Pick-Helfer | Gegner-Lane-Champ wählen → eigene Champs nach kombiniertem Score (eigene Bilanz gegen ihn gemischt mit der Meta-Winrate des Duells, plus kleiner Comfort-Faktor) und starke Meta-Konter, die du (fast) nie spielst |
| Matchups | eigener Champ vs. Lane-Gegner: Winrate, KDA, Gold-/CS-Diff @15 |
| Champion-Pool | je Champ: Winrate, KDA, CS/min, Kill-Beteiligung, Schadensanteil, Vision/min |
| Synergien & Duos | Winrate mit Mitspieler-Champs; wiederkehrende Mitspieler (≥ 2 Spiele) als Duo-Partner |
| Lane-Phase | Gold-/CS-/XP-Diff @10/@15, Tode vor Minute 15, Winrate bei Vorsprung/Rückstand |
| Spiellänge | Winrate < 25 min / 25–35 min / > 35 min |
| Tageszeit & Wochentag | Winrate je Stunde (Browser-Zeitzone) und Wochentag |
| Tilt | Winrate nach 0, 1, 2, 3+ Niederlagen in Folge |
| Sessions | Winrate nach Position des Spiels in der Session |
| Objectives | Drachen, Barone, Herolde, Türme, First-Blood-Rate |
| Trend | Winrate und KDA pro Patch |

  Die Seite ist in Reiter aufgeteilt (`?tab=overview|matchups|champions|lane|team|habits|objectives|patches`).
  Globale Filter in der URL: `champion`, `role`, `period` (`all`, `30d`, `patch`), `min` (1/3/5/10 Spiele,
  Standard 3), `q` (Suche). Lange Tabellen zeigen die Top 10, jeder Abschnitt hat ein automatisches Kurzfazit.

## Schnellstart (Windows)

Voraussetzung: Elixir 1.20 mit Erlang/OTP 29.

```powershell
mix setup                         # Deps, SQLite-DB, Assets
$env:RIOT_API_KEY = "RGAPI-..."   # im SELBEN Terminal wie der Server
mix phx.server                    # → http://localhost:4000
```

- cmd.exe statt PowerShell: `set RIOT_API_KEY=RGAPI-...`
- Dauerhaft: `setx RIOT_API_KEY "RGAPI-..."` – wirkt erst in **neu geöffneten** Terminals.

## Riot-API-Key

- Key auf <https://developer.riotgames.com> holen. Der Development-Key **läuft nach 24 h ab** – dann neu
  erzeugen und die Variable neu setzen.
- Limits: 20 Requests/s und 100 Requests/2 min; die App hält sie selbst ein.
- Folge: 1000 Matches inkl. Timelines ≈ 2000 Calls ≈ **40 min Backfill pro Spieler**.
- Der Key kommt nur aus `RIOT_API_KEY` (gelesen in `config/runtime.exs`) – nie committen.

## Architektur

Functional Core / Imperative Shell + Ports & Adapters:

```
Web (LiveView) ──► Shell (Profiles, Sync, Insights) ──► Ports (behaviours) ◄── Adapter (HTTP, Ecto, Fakes)
                          │
                          ▼
                  Functional Core (pure)
```

| Schicht | Module | Aufgabe |
|---|---|---|
| Functional Core | `Profiles.Core`, `Matches.Core`, `Insights.Core`, `Sync.Core`, `RateLimit.Core` | Reine Funktionen, alle Datenentscheidungen; kein IO, keine Zeit, keine Config |
| Ports | `Ports.RiotApi`, `Ports.MatchStore` | Behaviours; `impl/0` liefert den konfigurierten Adapter |
| Adapter | `Adapters.RiotHttp` (Req), `Adapters.MatchStoreEcto` (SQLite); Tests: `RiotFake`, `MatchStoreMemory` | Nur Übersetzung HTTP/SQL ↔ Structs und Fehler-Mapping |
| Shell | `Profiles`, `Sync` (+ Worker), `Insights` | Orchestrierung, Seiteneffekte, Prozesse, Zeit |
| Web | LiveViews unter `lib/elixir_lol_code_web/live/` | Reden nur mit der Shell |

- Domäne, Shell, Ports, Adapter: `lib/elixir_lol_code/`; Web: `lib/elixir_lol_code_web/`.
- Adapter-Wahl per Config: `config :elixir_lol_code, :riot_api, …` / `:match_store, …` (Test: Fakes).
- Riot-Endpunkte: account-v1, summoner-v4, league-v4, match-v5 (inkl. Timeline); Bilder via Data Dragon.

## Entwicklung & Tests

```powershell
mix test
mix format --check-formatted
mix compile --warnings-as-errors
```

- Core: reine ExUnit-Tests mit JSON-Fixtures aus `test/support/fixtures/riot/`.
- Adapter: `Req.Test`-Stubs bzw. Ecto-Sandbox; Shell/LiveView: `RiotFake` + `MatchStoreMemory`.
- Kein Test geht ins Netz – für Tests ist kein API-Key nötig.

## Hinweis

Inoffizielles Fanprojekt. ElixirLolCode isn't endorsed by Riot Games and doesn't reflect the views or opinions
of Riot Games or anyone officially involved in producing or managing Riot Games properties.
