# ElixirLolCode – League-of-Legends-Guide (Phoenix 1.7, Elixir 1.15)

## Architektur: Functional Core / Imperative Shell + Ports & Adapters

```
Web (LiveView)  ──►  Shell (ElixirLolCode.Profiles)  ──►  Port (behaviour)  ◄── Adapter (HTTP / Fake)
                              │
                              ▼
                     Functional Core (pure)
```

| Schicht | Module | Regeln |
|---|---|---|
| **Functional Core** | `lib/elixir_lol_code/profiles/core.ex`, Structs in `lib/elixir_lol_code/profiles/*.ex` | Nur reine Funktionen. Kein IO, kein HTTP, kein `Application.get_env`, keine Prozesse, keine Zeit (`DateTime.utc_now`) – alles kommt als Argument rein. Bekommt rohe JSON-Maps (String-Keys) und liefert Domänen-Structs. |
| **Port** | `lib/elixir_lol_code/ports/riot_api.ex` | `@behaviour` mit `@callback`s. Liefert rohe dekodierte JSON-Maps oder `{:error, reason}`. Kein Domänenwissen. |
| **Adapter** | `lib/elixir_lol_code/adapters/riot_http.ex` (Req), `test/support/riot_fake.ex` | Implementieren den Port. Nur Übersetzung HTTP ↔ Map, Fehler-Mapping. Keine Geschäftslogik. |
| **Imperative Shell** | `lib/elixir_lol_code/profiles.ex` | Orchestriert: Port aufrufen → Core füttern. Hier (und nur hier) sitzen Seiteneffekte, Nebenläufigkeit, Konfiguration. Möglichst dünn, keine `if`-Logik über Daten, die der Core entscheiden kann. |
| **Web** | `lib/elixir_lol_code_web/live/*` | Spricht nur mit der Shell (`ElixirLolCode.Profiles`), nie direkt mit Adapter oder Port. |

Welcher Adapter aktiv ist: `config :elixir_lol_code, :riot_api, <Modul>` (prod/dev: `RiotHttp`, test: `RiotFake`).
API-Key: Umgebungsvariable `RIOT_API_KEY` → `config :elixir_lol_code, :riot_api_key`. Niemals committen.

## Fehler-Konvention
Port/Adapter: `{:error, :not_found | :unauthorized | :forbidden | :rate_limited | {:http_error, status} | {:transport_error, term}}`.
Core-Validierung: `{:error, :invalid_riot_id | :invalid_platform}`.

## Tests
- Core: reine ExUnit-Tests mit Fixtures aus `test/support/fixtures/riot/*.json` (`async: true`).
- Adapter: `Req.Test`-Stubs, kein echtes Netz.
- Shell/LiveView: über `RiotFake`.
- `mix test` und `mix format --check-formatted` müssen grün sein.

## Riot-Endpunkte
- account-v1 (regional: europe/americas/asia): `/riot/account/v1/accounts/by-riot-id/{gameName}/{tagLine}`
- summoner-v4 (platform, z. B. euw1): `/lol/summoner/v4/summoners/by-puuid/{puuid}`
- league-v4 (platform): `/lol/league/v4/entries/by-puuid/{puuid}`
- match-v5 (regional): `/lol/match/v5/matches/by-puuid/{puuid}/ids?start=0&count=20`, `/lol/match/v5/matches/{matchId}`
- Header: `X-Riot-Token`. Bilder/Static Data: Data Dragon (`https://ddragon.leagueoflegends.com`).
