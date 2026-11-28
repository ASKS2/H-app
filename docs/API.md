# Nexus API contract (v1)

The contract between the Rust server (`server/`), the Flutter app (`lib/`) and the Python tools (`tools/`). It is the single source of truth: if code and this file disagree, fix one of them in the same pull request.

Status: draft for the first implementation. Change it by pull request and tell the team, since three codebases depend on it.

## Principles

- **The server owns the simulation** (ambulance movement, bed drift, dispatch queue). Clients send commands and render what the server reports.
- **The app keeps its own copy of the simulation** (`lib/state/nexus_store.dart`) as an offline fallback. Both must give the same results, which is enforced with shared test vectors (see below).
- JSON over HTTP, plus one WebSocket for live updates. All field names are `snake_case`. Timestamps are ISO-8601 UTC strings (`2026-11-28T11:50:04Z`). Coordinates are WGS84 decimal degrees.
- No authentication in v1. It is a LAN demo with simulated data; do not expose the server to the internet.
- Base path: `/api/v1`. Default port: `8080`.

## Enums

| Enum | Values |
|------|--------|
| `condition` | `cardiac`, `stroke`, `trauma`, `burns`, `breathing`, `maternity`, `other` |
| `severity` | `critical`, `serious`, `stable` |
| `status` | `requested`, `dispatched`, `en_route`, `arrived`, `handed_over` |
| `ambulance_state` | `available`, `to_scene`, `at_scene`, `to_hospital`, `at_hospital`, `busy` |

## Objects

```jsonc
// Hospital
{ "id": "aiims", "name": "AIIMS Delhi", "area": "Ansari Nagar",
  "lat": 28.5672, "lng": 77.2100,
  "specialties": ["cardiac", "stroke", "trauma", "burns", "breathing", "maternity"],
  "capacity": 40, "free_beds": 17 }

// Ambulance
{ "id": "amb01", "callsign": "DL-AMB-01", "lat": 28.61, "lng": 77.21,
  "state": "available", "request_id": null }

// Vitals
{ "heart_rate": 112, "systolic": 90, "diastolic": 60, "spo2": 94,
  "note": "Sweating", "at": "2026-11-28T11:50:04Z" }   // numeric fields nullable

// Request
{ "id": "NX-1001", "patient_name": "Asha", "age": 52,
  "condition": "cardiac", "severity": "critical", "notes": "Chest pain",
  "lat": 28.6315, "lng": 77.2167,
  "status": "dispatched", "hospital_id": "aiims", "ambulance_id": "amb04",
  "waiting_for_unit": false,
  "created_at": "2026-11-28T11:49:00Z",
  "timeline": { "requested": "2026-11-28T11:49:00Z", "dispatched": "2026-11-28T11:49:03Z" },
  "vitals": [],
  "eta_to_patient_s": 312.4,      // null if no ambulance assigned yet
  "eta_to_hospital_s": 840.0 }    // null until a hospital is chosen

// HospitalMatch (returned by /matches)
{ "hospital_id": "aiims", "distance_km": 7.2, "eta_seconds": 1210.0,
  "eta_score": 0.55, "specialty_score": 1.0, "bed_score": 1.0,
  "score": 0.82, "suitable": true }
```

`age` and the vitals numbers are nullable. `patient_name` blank becomes `"Unknown patient"`. Request ids are `NX-` plus a counter starting at 1001.

## Endpoints

| Method and path | Body | Returns | Notes |
|-----------------|------|---------|-------|
| `GET /health` | | `{ "ok": true, "version": "..." }` | |
| `GET /hospitals` | | `Hospital[]` | |
| `PATCH /hospitals/{id}/beds` | `{ "delta": -1 }` | `Hospital` | Result is clamped to `0..capacity`. |
| `GET /ambulances` | | `Ambulance[]` | |
| `GET /requests` | | `Request[]` | Newest first. |
| `POST /requests` | `{ patient_name, age?, condition, severity, notes, lat, lng }` | `Request` (201) | Status `requested`, no hospital. |
| `GET /requests/{id}` | | `Request` | |
| `GET /requests/{id}/matches` | | `HospitalMatch[]` | Ranked best first, computed live from current beds. |
| `POST /requests/{id}/dispatch` | `{ "hospital_id": "aiims" }` | `Request` | Reserves one bed, assigns the nearest available unit or queues the request. 409 if already dispatched. |
| `POST /requests/{id}/pickup` | | `Request` | Crew confirms patient on board. 409 unless the unit is `at_scene`. |
| `POST /requests/{id}/vitals` | `Vitals` (without `at`) | `Request` | |
| `POST /requests/{id}/handover` | | `Request` | 409 unless status is `arrived`. Frees the ambulance. |
| `GET /sim` | | `{ "speed": 5 }` | |
| `PUT /sim` | `{ "speed": 20 }` | `{ "speed": 20 }` | Allowed: `1`, `5`, `20`. |

**Errors:** `{ "error": { "code": "conflict", "message": "..." } }` with HTTP `400` (`bad_request`), `404` (`not_found`), `409` (`conflict`).

## Live updates: `GET /ws` (WebSocket)

The server sends text frames, each one JSON object with a `type`. Clients send nothing (commands use the REST endpoints above).

| `type` | Payload | When |
|--------|---------|------|
| `snapshot` | `{ hospitals, ambulances, requests, sim }` | Once, right after connecting. |
| `ambulances` | `{ ambulances: Ambulance[] }` | Every tick, only units whose position or state changed. |
| `request` | `{ request: Request }` | Whenever a request changes (including ETA refresh each tick for open requests). |
| `hospital` | `{ hospital: Hospital }` | Whenever beds change. |
| `sim` | `{ speed }` | Speed changed. |

If the socket drops, the client reconnects with backoff and applies the next `snapshot` over its local state.

## Simulation rules (must match the app)

These are implemented today in `lib/services/geo.dart`, `lib/services/matching.dart` and `lib/state/nexus_store.dart`. The server must reproduce them exactly.

| Rule | Value |
|------|-------|
| Distance | haversine, Earth radius 6,371,000 m |
| Road factor | 1.4 |
| Ambulance speed | 30 km/h (8.333 m/s) |
| ETA (seconds) | `distance_m * 1.4 / (30 / 3.6)` |
| Straight-line movement per sim second | `(30 / 3.6) / 1.4` m (idle patrol uses half) |
| Tick | every 250 ms of real time advances `0.25 * speed` simulated seconds |
| Speeds | 1, 5 (default), 20 |
| Auto pickup | after 15 simulated seconds at the patient |
| Bed drift | every 25 simulated seconds, one random hospital changes free beds by +1 or -1, clamped |
| Idle unit goes busy | probability `dt / 900` per tick, busy for `90 + rand(180)` s |
| Fleet | 15 units, every fifth starts busy |
| Hospitals | 11 (see `lib/data/delhi_data.dart`); this seed is the contract, so the server uses the same ids, coordinates, specialties and capacities |

**Scoring** (`score = 0.4*eta + 0.3*specialty + 0.3*beds`):

- `eta_score = clamp(1 - (eta_minutes / 45), 0, 1)`
- `specialty_score = 1` if the hospital supports the condition (`other` is supported everywhere), else `0`
- `bed_score = 0` if no free beds, else `clamp(free_beds / 8, 0, 1)`
- `suitable = specialty_score > 0 and free_beds > 0`
- Ranking: suitable hospitals first, then by `score` descending.

**Dispatch:** nearest `available` ambulance by haversine distance to the patient. If none, `waiting_for_unit = true` and the request is retried every tick, `critical` before `serious` before `stable`, then oldest first.

## Shared test vectors

`shared/test-vectors/*.json` hold input and expected-output pairs that both the Rust server and the Dart app load in their tests, so the two implementations cannot drift.

- `matching.json`: `{ "hospitals": [...], "cases": [ { "request": {...}, "expected": [ {hospital_id, score, suitable, eta_seconds} ] } ] }`
- `geo.json`: `{ "cases": [ { "from": [lat, lng], "to": [lat, lng], "meters": ..., "eta_seconds": ... } ] }`

Tolerance for floats: `1e-6` for scores, `0.5` m for distances.

## Database

SQLite (see `server/migrations/0001_init.sql`). The schema holds the current world state so the server can restart without losing requests. Positions of ambulances are stored too, but the simulation is the source of truth while the server runs.

## Versioning

Breaking changes bump the base path (`/api/v2`). Adding a field to a response is not breaking, so clients must ignore fields they do not know.
