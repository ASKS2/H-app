# Nexus server

The Rust backend for Nexus: it owns the simulation (ambulances, beds, dispatch queue) and lets several phones stay in sync over a WebSocket. Built with axum, tokio and SQLite (rusqlite). Everything is **simulated data** around Delhi NCR.

The contract is [`docs/API.md`](../docs/API.md) and the schema is [`migrations/0001_init.sql`](migrations/0001_init.sql). The rules (distance, ETA, scoring, dispatch queue, speeds) are ported from `lib/state/nexus_store.dart`, `lib/services/geo.dart` and `lib/services/matching.dart`, and checked against the shared vectors in [`shared/test-vectors/`](../shared/test-vectors).

## Run it

You need Rust (stable) and, on Windows, the Visual Studio C++ build tools (SQLite is compiled from source).

```powershell
cd server
cargo run
```

```
Nexus server listening on http://0.0.0.0:8080/api/v1 (database: nexus.db)
```

It binds `0.0.0.0`, so phones on the same Wi-Fi reach it at `http://<this PC's LAN IP>:8080/api/v1` (find the IP with `ipconfig`; Windows Firewall may ask to allow it on private networks). There is no authentication: use it on a trusted LAN only.

| Setting | Default | What it does |
|---------|---------|--------------|
| `PORT` | `8080` | Listening port |
| `NEXUS_DB` | `nexus.db` | SQLite file. Created and seeded on first start; later starts load it, so requests survive a restart. Delete the file to reset the demo. |
| `NEXUS_SEED` | `7` | Seed for the random start positions and bed counts of a new database |

```powershell
$env:PORT = "9000"; $env:NEXUS_DB = "demo.db"; cargo run
```

## Check it

```powershell
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test
```

The tests cover geo/ETA, scoring and ranking, dispatch (nearest unit, queue priority), the status flow, persistence across a restart, the WebSocket, and the whole citizen flow through HTTP. `tests/vectors.rs` re-checks the committed shared vectors; regenerate them only when the rules in `docs/API.md` change on purpose:

```powershell
cargo run --example gen_vectors
```

## The 5-step demo with curl

Use `curl.exe` in PowerShell 7 (plain `curl` is an alias for something else; Windows PowerShell 5.1 needs the inner quotes escaped as `\"`). Start with a fresh database so the request is `NX-1001`. The clock is slow at the default 5x, so speed it up first.

```powershell
$B = "http://localhost:8080/api/v1"
curl.exe -s $B/health
curl.exe -s -X PUT $B/sim -H "Content-Type: application/json" -d '{"speed":20}'
```

**1. Citizen reports an emergency** (Connaught Place, cardiac, critical):

```powershell
curl.exe -s -X POST $B/requests -H "Content-Type: application/json" -d '{"patient_name":"Asha","age":52,"condition":"cardiac","severity":"critical","notes":"Chest pain","lat":28.6315,"lng":77.2167}'
```

**2. See the ranked hospitals** (best first; `rml` ranks first for this patient):

```powershell
curl.exe -s $B/requests/NX-1001/matches
```

**3. Dispatch**: reserves a bed and assigns the nearest available ambulance:

```powershell
curl.exe -s -X POST $B/requests/NX-1001/dispatch -H "Content-Type: application/json" -d '{"hospital_id":"rml"}'
```

Poll until the status is `en_route`. The ambulance drives to the patient and the pickup confirms itself after 15 simulated seconds. The crew can also confirm early once the unit is `at_scene` with `curl.exe -s -X POST $B/requests/NX-1001/pickup`.

```powershell
curl.exe -s $B/requests/NX-1001
```

**4. The crew sends vitals** (the hospital sees them on the same request):

```powershell
curl.exe -s -X POST $B/requests/NX-1001/vitals -H "Content-Type: application/json" -d '{"heart_rate":112,"systolic":90,"diastolic":60,"spo2":94,"note":"Sweating"}'
```

**5. Hand over** once the status is `arrived` (earlier calls get a 409):

```powershell
curl.exe -s -X POST $B/requests/NX-1001/handover
```

Watch it live from any WebSocket client (for example `npx wscat -c ws://localhost:8080/api/v1/ws`): a `snapshot` arrives first, then `ambulances`, `request`, `hospital` and `sim` events.

In a POSIX shell the same commands work unchanged, with `curl` instead of `curl.exe`.

## Layout

```
src/geo.rs       haversine, ETA, movement step
src/matching.rs  hospital scoring and ranking
src/world.rs     the simulation: dispatch, queue, fleet, bed drift, status flow
src/seed.rs      the 11 hospitals and 15 ambulances
src/db.rs        SQLite load and save (migrations/0001_init.sql)
src/state.rs     shared state, persistence and the WebSocket broadcast
src/api.rs       REST routes and the WebSocket
tests/           HTTP integration tests and the shared-vector checks
```

The world lives in memory while the server runs. Every change is written to SQLite in the same step and broadcast to connected WebSocket clients.
