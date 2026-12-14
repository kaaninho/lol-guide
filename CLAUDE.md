# ElixirLolCode – League-of-Legends-Guide (Phoenix 1.8, LiveView 1.2, Elixir 1.20 / OTP 29, SQLite)

## Architektur: Functional Core / Imperative Shell + Ports & Adapters (STRIKT)

```
Web (LiveView) ──► Shell (Profiles, Sync, Insights, …) ──► Ports (behaviours) ◄── Adapter (HTTP, Ecto, Fakes)
                          │
                          ▼
                  Functional Core (pure)
```

| Schicht | Module | Regeln |
|---|---|---|
| **Functional Core** | `Profiles.Core`, `Matches.Core`, `Insights.Core`, `Sync.Core`, `RateLimit.Core` + Structs | Nur reine Funktionen. Kein IO, kein HTTP, kein Repo, kein `Application.get_env`, keine Prozesse/PubSub, kein Logger, keine aktuelle Zeit (`DateTime.utc_now`) – alles kommt als Argument rein. Jede Entscheidung über Daten gehört hierher. |
| **Ports** | `Ports.RiotApi`, `Ports.MatchStore`, `Ports.RankHistoryStore`, `Ports.LaneStore`, `Ports.BuildStore`, `Ports.GameData`, `Ports.LiveClient` | `@behaviour` mit `@callback`s. `impl/0` liefert den konfigurierten Adapter. |
| **Adapter** | `RiotHttp` (Req, hinter dem Decorator `RiotRateLimited`), `*Ecto` (SQLite), `DDragonHttp`, `LiveClientHttp`; Test: `RiotFake`, `*Memory`, `GameDataFake`, `LiveClientFake` (Übersicht: `docs/STAND.md`) | Implementieren genau einen Port. Nur Übersetzung (HTTP/SQL ↔ Map/Struct) und Fehler-Mapping. Keine Geschäftslogik. |
| **Imperative Shell** | `Profiles`, `Sync` (+ Worker), `Insights`, `RankHistory`, `LaneDetails`, `Builds`, `LiveGame`, `LiveClient`, `ItemAdvice`, `EnemyTeam`, `Champions`, `StaticData`, `RateLimiter` | Orchestriert: Port aufrufen → Core füttern → Ergebnis speichern/senden. Seiteneffekte, Nebenläufigkeit, Konfiguration, Zeit leben NUR hier. Dünn halten. |
| **Web** | `lib/elixir_lol_code_web/live/*` | Spricht nur mit Shell-Modulen, nie direkt mit Adaptern, Ports oder dem Repo. |

Adapter-Auswahl je Port per Config-Schlüssel (`:riot_api`, `:match_store`, `:rank_history_store`, `:lane_store`, `:build_store`, `:game_data`, `:live_client`; test: Fakes/Memory). Neue Store-Ports bekommen geteilte Contract-Tests in `test/support/*_contract.ex`.
API-Key: Umgebungsvariable `RIOT_API_KEY` → `:riot_api_key`. Niemals committen.

## Domäne
- `Profiles.*`: Live-Profil (Rang + letzte 20 Matches), nicht gespeichert.
- `Matches.PlayerGame`: ein gespeichertes Solo/Duo-Match (queue 420) aus Sicht EINES Spielers, alle 10 Teilnehmer
  werden gespeichert. Inkl. Lane-Gegner und Timeline-Diffs @10/@15. Eingabe für alle Insights.
- `Matches.TrackedPlayer`: jeder gesuchte Spieler wird getrackt; `auto_sync` (periodisch) an/aus,
  Backfill bis `backfill_target` (Default 1000).
- `Insights.Row` / `Insights.Report`: Ergebnisse der Analysen.

## Fehler-Konvention
Port/Adapter: `{:error, :not_found | :unauthorized | :forbidden | :rate_limited | {:http_error, status} | {:transport_error, term}}`.
Core-Validierung: `{:error, :invalid_riot_id | :invalid_platform | :invalid_match}`.

## Tests
- Core: reine ExUnit-Tests (`async: true`), Fixtures in `test/support/fixtures/riot/*.json` (inkl. `timeline_*.json`).
- Adapter: `Req.Test`-Stubs bzw. Ecto-Sandbox; nie echtes Netz.
- Shell/LiveView: über `RiotFake` und `MatchStoreMemory` (global → `async: false`, `MatchStoreMemory.reset()` im setup).
- `mix compile --warnings-as-errors`, `mix test` und `mix format --check-formatted` müssen grün sein.

## Arbeitsweise (Agents)
- Jeder Agent arbeitet in seinem eigenen git-Worktree auf seinem eigenen Branch.
- Kleine, häufige Commits: jeder Commit kompiliert und seine Tests sind grün. Tests gehören in DENSELBEN Commit wie der Code,
  den sie prüfen (kein "erst Code, Tests später"). Commit-Message im Imperativ,
  eine Zeile Zusammenfassung + kurzer Body, was und warum. Trailer:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
- Verträge (Structs, Port-Callbacks, Core-`@spec`s) nicht ändern. Wenn nötig: im Abschlussbericht begründen.
- Nur die eigenen Dateien anfassen; nie pushen, nie auf main committen, nie selbst nach main mergen
  (die Integration macht der Koordinator, siehe unten).

## Git-Historie: linear, ein Merge-Commit pro Feature
main hat eine LINEARE Historie aus Feature-"Blasen": jedes Feature (auch Fixes und Doku) ist
eine Reihe von Commits auf einem eigenen Branch, die mit genau einem Merge-Commit auf main landet.
So sieht man in `git log --graph`, welche Commits zu welchem Feature gehören.

- Branch-Namen: `feat/<thema>`, `fix/<thema>`, `docs/<thema>`, `chore/<thema>`; immer von der aktuellen main abzweigen.
- NIE main oder andere Branches in einen Feature-Branch mergen. Neuen Stand von main holen = `git rebase main`.
  Braucht ein Feature ein anderes, wird erst das andere nach main integriert, dann rebased.
- Integration (Koordinator): erst den Branch auf main rebasen, Tests grün, dann
  `git switch main && git merge --no-ff <branch>` (Message `Merge branch '<branch>'` + eine Zeile, was das Feature bringt).
  Kein Fast-Forward, kein Squash, kein Merge eines nicht rebasten Branches.
- Ergebnis-Check: `git log --graph --oneline` zeigt eine gerade Linie auf main, jede Blase zweigt
  vom direkt vorherigen Merge-Commit ab.
- Nach der Integration den Feature-Branch und seinen Worktree löschen.

## Riot-Endpunkte
- account-v1 (regional: europe/americas/asia/sea): `/riot/account/v1/accounts/by-riot-id/{gameName}/{tagLine}`
- summoner-v4 (platform, z. B. euw1): `/lol/summoner/v4/summoners/by-puuid/{puuid}`
- league-v4 (platform): `/lol/league/v4/entries/by-puuid/{puuid}`
- match-v5 (regional): `/lol/match/v5/matches/by-puuid/{puuid}/ids?start=&count=(≤100)&queue=&startTime=`,
  `/lol/match/v5/matches/{matchId}`, `/lol/match/v5/matches/{matchId}/timeline`
- Rate-Limits Development-Key: 20 Requests/1 s und 100 Requests/2 min (pro Region-Host gezählt; app-weit einhalten).
- Header: `X-Riot-Token`. Bilder/Static Data: Data Dragon (`https://ddragon.leagueoflegends.com`).
