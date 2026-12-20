# RiftLedger

League-of-Legends-Guide als Phoenix-LiveView-App (ähnlich op.gg/u.gg, UI auf Deutsch): Riot-ID suchen, Profil
ansehen und aus der gespeicherten Ranked-Solo/Duo-Historie plus eigenen Meta-Daten konkrete Hinweise ableiten –
vor dem Spiel (Champion-Auswahl), im Spiel (Live-Begleiter, Item-Empfehlung) und danach (Spielauswertung,
Erkenntnisse, Ziele). Im Code heißt die App noch `ElixirLolCode`.

**Stack:** Elixir · Phoenix 1.8 · LiveView 1.2 · SQLite (Ecto) · Req · Tailwind

**Ausführlicher Stand je Bereich, Schwellen, offene Punkte, Einrichtung auf neuem Rechner:**
[`docs/STAND.md`](docs/STAND.md) · **Architektur- und Arbeitsregeln:** [`CLAUDE.md`](CLAUDE.md)

## Funktionen

Spieler-Seiten liegen unter `/summoners/:platform/:riot_id` (z. B. `/summoners/euw1/Name-EUW` für `Name#EUW`),
in der Tabelle als `…` abgekürzt.

| Seite | Pfad | Kurz |
|---|---|---|
| Übersicht | `/` | Startseite für den Standardspieler: Live-Spiel bzw. Champion-Auswahl, letztes Spiel, Form, Champions im Patch, Ziele, Daten & Crawler, Patch-Änderungen |
| Suche | `/search` | Riot-ID + Server |
| Profil | `…` | Rang, letzte 20 Spiele, Rangverlauf, Sync-Panel (manuell/automatisch, Backfill bis 1000 Spiele), Riot-Anfragekontingent |
| Spielauswertung | `…/games/:match_id` | Ein Spiel gegen Meta bzw. eigene Historie: Werte @10/@15, KDA, frühe Tode, Build vs. Meta, 1–3 Hinweise, Ziele, „Picker“-Zeile |
| Erkenntnisse | `…/insights` | Auswertungen der Historie in Reitern (siehe unten) |
| Ziele | `…/goals` | Trainingsziele (CS, Tode, Vision, Gold @15 …) je Champion/Rolle mit Quote, Serie, Trend |
| Lane | `…/lane` | Minute 1–15 je Champion/Matchup: Gold-/CS-/XP-Kurven, Tode, Minikarte, Tipps |
| Builds | `…/builds` | Item-Kerne, Runen, Beschwörerzauber, Skill-Reihenfolge mit Winrate, eigene vs. Meta |
| Notizen | `…/notes` | Eigene Notizen je Matchup, Gegner oder Champion; erscheinen in Champion-Auswahl, Live-Spiel und Zweitbildschirm |
| Champion-Auswahl | `…/champ-select` | Liest die laufende Auswahl aus dem League-Client: Pick-Vorschläge aus dem eigenen Pool mit Begründung und Draft-Zuschlag (Teamzusammenstellung), starke Konter, Bann-Vorschläge; ohne bekannten Lane-Gegner Blind-Pick mit Gegner-Vorhersage |
| Live-Spiel | `…/live` | Laufendes Spiel: Gegner-Team auf einen Blick, genau ein „Kauf jetzt“ (Standard-Kaufpfad, bei akuter Lage die Antwort aufs Gegnerteam) mit Begründung, Teilkauf fürs aktuelle Gold und Plan der nächsten Käufe, darunter weitere Antworten auf das Gegnerteam mit Stufe, Matchup-Karte, Gegner-Steckbrief, Item-Vergleich, Spickzettel |
| Zweitbildschirm | `…/live/screen` | Vollbild für Handy/Tablet ohne Navigation: „Kauf jetzt“ mit Plan, weitere Antworten, Item-Vergleich, Spickzettel |
| Meta | `/meta`, `/meta/:champion` | Tierliste je Rolle aus Silber/Gold-Spielen des eigenen Meta-Crawlers, Champion-Detail mit Matchups, Builds, Änderung zum Vorpatch; Crawler-Status |
| Einstellungen | `/settings` | Standardspieler, League-Client-Lockfile, Meta-Crawler, Sync-Intervall, Meta-Bereinigung, Sync nach dem Spiel, Server-Logs |
| LiveDashboard | `/dev/dashboard` | Phoenix LiveDashboard, nur in dev |

### Erkenntnisse (`…/insights?tab=…`)

| Reiter | Inhalt |
|---|---|
| Überblick (`overview`) | Pick-Helfer: Gegner wählen → eigene Champions nach Score (eigene Bilanz gemischt mit Meta + Comfort) und starke Meta-Konter, je mit Begründung und aufklappbarer Matchup-Karte; ohne Gegner sicherste Blind-Picks. „Wie gut ist der Picker?“ (Abgleich der Vorschläge aus der Champion-Auswahl mit den gespielten Spielen). Kurzfazit-Kacheln aller Bereiche |
| Matchups (`matchups`) | eigener Champion vs. Lane-Gegner: Winrate, KDA, Gold-/CS-Diff @15, Notizen |
| Champions (`champions`) | Werte je Champion und Lernkurve (ab wann ein Champion „sitzt“) |
| Pool (`pool`) | Pool-Planer: welche 2–3 Champions decken die meisten Gegner der Rolle ab, was lohnt sich zu lernen |
| Lane (`lane`) | Gold-/CS-/XP-Diff @10/@15, Tode vor Minute 15, Winrate bei Vorsprung/Rückstand |
| Tode (`deaths`) | Wo, wann und wie du stirbst (Phase, Kartenbereich, alleine, Heatmap) |
| Team & Duo (`team`) | Synergien mit Mitspieler-Champions, wiederkehrende Duo-Partner |
| Gewohnheiten (`habits`) | Tilt, Sessions, Tageszeit/Wochentag, Spiellänge |
| Objectives (`objectives`) | Drachen, Barone, Herolde, Türme, First Blood |
| Patches (`patches`) | Winrate und KDA je Patch |

Globale Filter in der URL: `champion`, `role`, `period` (`all`, `30d`, `patch`), `min` (Mindestspiele), `q` (Suche).
Abschnitte sind einklappbar und haben ein automatisches Kurzfazit.

### Im Hintergrund

- **Match-Speicher:** Jeder gesuchte Spieler wird getrackt; seine Solo/Duo-Spiele (Queue 420) landen samt
  Timeline in SQLite. Sync manuell oder automatisch (Standard alle 15 Min.), nach Spielende optional ein Sync.
- **Meta-Crawler:** lädt im Hintergrund Ranked-Spiele von Silber/Gold-Spielern und zählt sie zu Meta-Daten
  (Winrates, Matchups, Builds); alte Patches werden stündlich bereinigt.
- **Rate-Limiting:** app-weit für alle Riot-Anfragen; der Crawler bekommt nur einen Hintergrundanteil.
- **Lokaler League-Client:** Champion-Auswahl (LCU-API über das Lockfile) und Live-Spiel-Daten
  (Live Client Data API, `127.0.0.1:2999`) werden nur gelesen, nur auf diesem PC.

## Riot-Richtlinien

RiftLedger hält sich an die Grundsätze für Drittanbieter-Tools:

- **Keine Timer** für Cooldowns, Beschwörerzauber, Ultimates oder Jungle-Camps.
- **Keine Automatisierung des Clients:** nur lesende Abfragen; RiftLedger pickt, bannt oder kauft nie selbst.
- **Keine De-Anonymisierung** in der Champion-Auswahl: es werden nur Champions verwendet, keine Namen von Mit-
  oder Gegenspielern.
- **Nur Informationen, die im Spiel ohnehin sichtbar sind** (z. B. Items und Werte aus der Tab-Ansicht).

Inoffizielles Fanprojekt, nicht von Riot Games unterstützt. RiftLedger isn't endorsed by Riot Games and doesn't
reflect the views or opinions of Riot Games or anyone officially involved in producing or managing Riot Games
properties. Bilder und Static Data über Data Dragon.

## Voraussetzungen

- Elixir mit Erlang/OTP (entwickelt mit Elixir 1.20 / OTP 29; `mix.exs` verlangt Elixir `~> 1.17`).
- Riot-API-Key von <https://developer.riotgames.com>.
- Für Champion-Auswahl und Live-Spiel: League of Legends auf demselben PC.

## Setup & Start (Windows/PowerShell)

```powershell
mix setup                          # Deps, SQLite-DB, Assets
$env:RIOT_API_KEY = "<dein-key>"   # im SELBEN Terminal wie der Server
mix phx.server                     # → http://localhost:4000
```

- Der Key wird **nur** aus der Umgebungsvariable `RIOT_API_KEY` gelesen (`config/runtime.exs`) – nie committen.
  Dauerhaft: `setx RIOT_API_KEY "<dein-key>"` (wirkt erst in neu geöffneten Terminals). `.env` ist gitignored.
- Der Development-Key **läuft nach 24 h ab** – dann im Developer-Portal neu erzeugen und die Variable neu setzen.
- Limits des Dev-Keys: 20 Anfragen/s und 100 Anfragen/2 Min. Ein Backfill von 1000 Spielen inkl. Timelines
  (≈ 2000 Anfragen) dauert daher grob 30–40 Min. pro Spieler.
- Die Datenbank (`elixir_lol_code_dev.db`) ist nicht im Git. Lockfile-Pfad des League-Clients und weitere
  Optionen unter `/settings`; Handy als Zweitbildschirm im WLAN: siehe [`docs/STAND.md`](docs/STAND.md).

## Tests

```powershell
mix test
mix format --check-formatted
mix compile --warnings-as-errors
```

Kein Test geht ins Netz – Riot-API, Data Dragon und League-Client werden durch Fakes bzw. `Req.Test`-Stubs
ersetzt; für Tests ist kein API-Key nötig.

## Architektur

Functional Core / Imperative Shell + Ports & Adapters:

```
Web (LiveView) ──► Shell (Profiles, Sync, Insights, …) ──► Ports (behaviours) ◄── Adapter (HTTP, Ecto, Fakes)
                          │
                          ▼
                  Functional Core (pure)
```

- **Functional Core** (`*.Core`): reine Funktionen, alle Datenentscheidungen; kein IO, keine Zeit, keine Config.
- **Ports** (`Ports.*`): Behaviours, Adapter je Port per Config wählbar (Prod: HTTP/Ecto, Test: Fakes/Memory).
- **Shell:** orchestriert Port → Core → Speichern/Senden; Prozesse, Zeit und Seiteneffekte leben nur hier.
- **Web:** LiveViews unter `lib/elixir_lol_code_web/live/`, sprechen nur mit der Shell.

Regeln: [`CLAUDE.md`](CLAUDE.md); Port-/Adapter-Landkarte und Konfigurationsschlüssel: [`docs/STAND.md`](docs/STAND.md).
