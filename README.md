# ResQ app 

**Smart Emergency Response & Hospital Coordination**
*Right hospital. Right ambulance. Right now.*

Nexus is an Android app that coordinates an emergency end to end, from the first request to the hospital handoff. It was designed for the HD-02 hackathon; the pitch deck is in [`docs/Nexus_HD-02_Pitch.pdf`](docs/Nexus_HD-02_Pitch.pdf). It has three parts: a Flutter app, a Rust server, and Python tools.

> Nexus is a hackathon prototype running on **simulated data**. It is **not** a medical device and must not be used for real emergencies. In a real emergency, call your local emergency number.

This file is the single place for everything about the project: what it is, how to run it, how it works, every decision made, and what is still open. Keep it current: when a decision or the status changes, update it in the same commit. A new teammate or a new Claude Code session should be able to pick up from here without the original chat.

Last updated: 2026-11-28

**Contents:** [Status](#status) · [The problem](#the-problem) · [How Nexus works](#how-nexus-works) · [Getting started](#getting-started) · [Architecture](#architecture) · [How the simulation works](#how-the-simulation-works) · [Server API](#server-api) · [Design](#design) · [Tests and CI](#tests-and-ci) · [Team rules](#team-rules) · [Decisions](#decisions) · [History](#history) · [Open items](#open-items) · [Known limitations](#known-limitations) · [Repo layout](#repo-layout)

## Status

- **On `main`, CI green:**
  - the Flutter app: simulation, hospital scoring, all three roles, the redesigned UI, 32 tests
  - the Rust server: REST and WebSocket API, SQLite, 62 tests
  - the Python tools: load simulator, contract checker, matching report, 61 tests
  - the API contract and shared test vectors
- **Not done:**
  - connecting the app to the server (with the built-in simulation as an offline fallback)
  - the Dart app loading the shared test vectors
  - an APK build and a run on an emulator or a real phone
- **Not verified:** the UI was reviewed from rendered PNGs with the grid map. Real OpenStreetMap tiles in dark mode, large font sizes and screen-reader order have not been checked on a device.

## The problem

Minutes are lost before care begins:

1. **Hospital search is guesswork.** Families and crews call around to find a hospital with the right specialty and free capacity.
2. **Ambulance data is siloed.** Unit availability and location sit in separate systems, so dispatch relies on phone calls.
3. **Handoffs happen late.** Hospitals often learn a patient's condition only on arrival.

## How Nexus works

| Step | What happens |
|------|--------------|
| 1. Request | Capture emergency type, severity and live location. |
| 2. Match | Rank nearby hospitals by capacity, specialty and ETA. |
| 3. Dispatch | Assign the nearest available ambulance. |
| 4. Handoff | Share the patient brief with the hospital and track status live. |

Status flow: `Requested -> Dispatched -> En route -> Arrived -> Handed over`.

**Three roles, one app.** A role picker switches between the views, so the full demo runs on one device:

- **Citizen:** reports the emergency (type, severity, patient, GPS or map pin), reviews the ranked hospitals, dispatches, and tracks the ambulance live.
- **Ambulance crew:** sees the job and the patient brief, confirms pickup, adds vitals (heart rate, blood pressure, SpO2, a note) that the hospital sees.
- **Hospital:** sees incoming patients and ETAs, adjusts free beds, confirms handover.

**Demo flow:** 1. Report emergency, 2. Review matches, 3. Dispatch unit, 4. Share patient brief, 5. Track to handover.

## Getting started

### The app (Flutter)

Requires Flutter 3.44.4 and the Android SDK.

```powershell
flutter doctor --android-licenses   # one time, a person has to accept Google's terms
flutter pub get
flutter analyze
flutter test
flutter run                         # on an emulator or connected phone
flutter build apk --release         # build/app/outputs/flutter-apk/app-release.apk
```

The map needs internet for OpenStreetMap tiles. Without it the map falls back to a plain grid and everything else still works. GPS is optional: if you are outside Delhi (or deny permission), tap the map to place the patient pin.

### The server (Rust)

Needs Rust stable and, on Windows, the Visual Studio C++ build tools (SQLite is compiled from source).

```powershell
cd server
cargo run
```

It listens on `http://0.0.0.0:8080/api/v1`, so phones on the same Wi-Fi reach it at `http://<this PC's LAN IP>:8080/api/v1` (Windows Firewall may ask to allow it). There is no authentication: use it on a trusted LAN only.

| Setting | Default | What it does |
|---------|---------|--------------|
| `PORT` | `8080` | Listening port |
| `NEXUS_DB` | `nexus.db` | SQLite file. Created and seeded on first start; later starts load it, so requests survive a restart. Delete the file to reset the demo. |
| `NEXUS_SEED` | `7` | Seed for the start positions and bed counts of a new database |

Checks: `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`. A curl walk-through of the 5-step demo is in [`server/README.md`](server/README.md).

### The tools (Python)

Needs Python 3.12 or newer, in a virtual environment.

```powershell
cd tools
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r requirements-dev.txt
python -m pytest                    # runs every tool against a mock server, no network
```

With the real server running (`cargo run` in `server/`):

```powershell
python check_contract.py --base-url http://localhost:8080    # does the server follow docs/API.md?
python loadsim.py --base-url http://localhost:8080 --count 20 --rate 2 --speed 20
python matching_report.py --base-url http://localhost:8080 --grid 6
```

These tools **write to the server** (requests, beds, speed). Use a development instance. Details and every option are in [`tools/README.md`](tools/README.md).

## Architecture

```
  Citizen / Crew / Hospital views (Flutter app, one role picker)
                    |
        NexusStore (in-app simulation)          <- today the app runs on this alone
                    |
   ------ planned: REST + WebSocket ------
                    |
        Rust server (axum, tokio, SQLite)       <- runs the same simulation, many phones in sync
                    ^
   Python tools: load simulator, contract checker, matching report (HTTP and WebSocket only)
```

- **One shared world.** `lib/state/nexus_store.dart` (`NexusStore`) holds the hospitals, ambulances and requests, and all three role views read and write it. That is why the crew and hospital see exactly what the citizen entered.
- **The server owns the simulation** when it is used: it moves ambulances, drifts beds, runs the dispatch queue, persists to SQLite and broadcasts changes. Clients send commands and render what it reports. The app keeps its own copy of the simulation as an offline fallback.
- **The contract** is [`docs/API.md`](docs/API.md): the single source of truth for the app, the server and the tools. The SQLite schema is `server/migrations/0001_init.sql`. Tell your teammate before changing the contract and keep all three in step.
- **Shared test vectors** in `shared/test-vectors/` are meant to be loaded by both the Rust server and the Dart app so their scoring cannot drift. Only the server loads them so far.

## How the simulation works

These rules live in the Dart app (`lib/`) and are reproduced by the Rust server (`server/src/`).

- **Tick:** every 250 ms the world advances by `0.25 x speed` simulated seconds. Speed is 1x, 5x (default) or 20x, set with the speed button in the app bar, so a long trip finishes quickly on stage.
- **Ambulances:** 15 simulated units across Delhi. Idle units wander; every fifth starts "busy" on another call and later frees up; idle units also randomly take other calls. They move in a straight line at 30 km/h divided by a 1.4 road factor, so travel time matches the ETA shown.
- **ETA:** straight-line distance x 1.4 (road factor) / 30 km/h, using haversine distance.
- **Hospitals:** 11 simulated hospitals (real names and approximate locations; capacities, specialties and bed counts are invented). Free beds drift by one about every 25 simulated seconds. Dispatching reserves one bed. The hospital view has +/- buttons to change free beds.
- **Hospital scoring:** ETA 40% + specialty 30% + free beds 30%. ETA scores 0 at 45 minutes or more; beds score full at 8 or more free. Hospitals that lack the specialty or have no free beds are unsuitable and always rank below suitable ones. "Other" emergencies match every hospital.
- **Dispatch:** the nearest available ambulance is assigned automatically. If none is free, the request is queued ("waiting for unit"), critical requests are served before serious before stable, and it is assigned as soon as a unit frees up.
- **Status flow:** Requested, Dispatched (unit heading to patient), En route (patient on board, heading to hospital), Arrived, Handed over. The unit auto-confirms pickup after 15 simulated seconds at the patient, or the crew taps "Patient on board" sooner. The hospital taps "Mark handed over" once the unit has arrived; that frees the ambulance.
- **GPS:** if the phone is more than 60 km from Delhi (or permission is denied), the pin stays in Delhi and the user taps the map to move it.

## Server API

Full contract: [`docs/API.md`](docs/API.md). JSON over HTTP, `snake_case`, base path `/api/v1`, no authentication.

| Method and path | Purpose |
|-----------------|---------|
| `GET /health` | Liveness and version |
| `GET /hospitals`, `PATCH /hospitals/{id}/beds` | List hospitals; change free beds by a delta (clamped to 0..capacity) |
| `GET /ambulances` | List units |
| `GET /requests`, `POST /requests`, `GET /requests/{id}` | List (newest first), create, read |
| `GET /requests/{id}/matches` | Ranked hospitals for a request, from the current beds |
| `POST /requests/{id}/dispatch` | Choose a hospital: reserves a bed, assigns the nearest unit or queues |
| `POST /requests/{id}/pickup` | Crew confirms the patient is on board (409 unless the unit is at the patient and still on this request) |
| `POST /requests/{id}/vitals` | Crew adds vitals |
| `POST /requests/{id}/handover` | Hospital takes the patient (409 unless `arrived`); frees the unit |
| `GET /sim`, `PUT /sim` | Read or set the sim speed (1, 5 or 20) |
| `GET /ws` | WebSocket: a `snapshot` first, then `ambulances`, `request`, `hospital` and `sim` events |

Errors: `{ "error": { "code", "message" } }` with 400 `bad_request`, 404 `not_found` or 409 `conflict`.

## Design

Neutral blue-black chrome from the pitch deck in dark mode, plus a light theme for sunlight; both follow the phone setting. Colour carries meaning only: red patient, teal ambulance, blue hospital, severity dots, and one red accent for the primary action. A heartbeat trace is the product mark and the status progress line. Tracking and the crew job are a full-screen map with a draggable bottom sheet. IBM Plex Sans and Mono are bundled under the SIL Open Font License.

Tokens live in `lib/theme.dart` (colours via `context.nx`, spacing `Sp`, radii `Rad`). The rules, the reasoning and the review process are in [`docs/superpowers/specs/2026-11-28-nexus-ui-redesign-design.md`](docs/superpowers/specs/2026-11-28-nexus-ui-redesign-design.md). The original app design is in [`docs/superpowers/specs/2026-11-28-nexus-app-design.md`](docs/superpowers/specs/2026-11-28-nexus-app-design.md).

To render the screens to PNG without a device: `$env:SHOTS_DIR = "build/shots"; flutter test tool/screenshots_test.dart`. Map tiles are not drawn in that tool (no network in tests), so maps show the grid.

## Tests and CI

| Part | Tests | Command |
|------|-------|---------|
| App | 32 (geo, matching, simulation, full-flow widget tests) | `flutter analyze`, `flutter test` |
| Server | 62 (unit, HTTP integration, WebSocket, restart persistence, shared vectors) | `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` |
| Tools | 61 (every tool against a mock server) | `python -m pytest` |

Tests avoid the network: build the app store with `NexusStore(useMapTiles: false, autoStart: false)` and advance time with `store.tick(seconds)`.

GitHub Actions run on every push to `main`: `ci.yml` (Flutter, pinned to 3.44.4 because Flutter 3.50 deprecates `package:flutter/material.dart` and breaks `flutter analyze`), `server.yml` (Rust), and `tools.yml` (Python: `pytest` against the mock, and a `real-server` job that builds the Rust server and runs `check_contract.py` against it).

## Team rules

Everyone works straight on `main`: no branches, no pull requests. The short version (full text in [`RULES.md`](RULES.md)):

1. `git pull` before you start and again before you push.
2. Never force-push or rewrite shared history.
3. Run the checks for what you touched, then push small and often.
4. No secrets in the repo.
5. Tell your teammate before editing the same file at the same time, especially `docs/API.md`, `lib/models/`, `lib/state/`, `lib/services/` and `server/src/world.rs`.
6. Update this README when a decision or the status changes.

Claude Code sessions follow the same rules: [`CLAUDE.md`](CLAUDE.md) points them here and to `RULES.md`.

## Decisions

Chosen with the project owner. Change them only on purpose and update this table.

| Question | Decision | Why |
|----------|----------|-----|
| "App, not website" | **Android app built with Flutter** | The pitch proposed a React web app; the owner wanted an installable app. Flutter and the Android SDK were already on the dev PC. |
| Which roles? | **All three in one app** with a role picker | One device runs the whole 5-step demo, and the patient brief is visibly shared. |
| Live multi-device sync? | **Yes, through a server, with the in-app simulation kept as an offline fallback** | The first design was one device only (works offline, cannot break on venue Wi-Fi). The owner then asked for a real backend so several phones stay in sync, as on the pitch's architecture slide. The fallback keeps the demo safe on bad Wi-Fi. |
| Backend | **Rust (axum + tokio) with SQLite**, REST plus one WebSocket | The owner asked for serious languages (Rust, SQL, Python, TypeScript). Rust: fast, one small binary, and the owner already builds Rust projects. SQLite needs no database server. |
| Python | **Tools only** | They talk to the server over HTTP and WebSocket and never import server code. |
| TypeScript | **Not used for now** | The backend is Rust. Revisit for a web admin view. |
| City | **Delhi NCR** | Real hospital names and approximate locations; everything else invented. |
| Map | **OpenStreetMap tiles via `flutter_map`**, plain grid fallback | Matches the pitch's "OpenStreetMap routing" line. No API key or billing; needs internet for tiles only. |
| Look | **IBM Plex, dark and light themes, neutral chrome, colour only for meaning** | A redesign applying anti-AI-slop UI rules. |
| Team workflow | **Everyone works straight on `main`** | The team started with branches and pull requests, then the owner removed them to keep it simple. |
| Rules scope | **General rules only**, no per-person ownership of screens | Teammates coordinate in chat. |
| Contract | **`docs/API.md` is the single source of truth** | Three codebases depend on it. |
| License | **MIT** | Default for a hackathon project; easy to change. |

## History

All on 2026-11-28.

1. Read the pitch deck (`Nexus_HD-02_Pitch.pdf`) and asked design questions (platform, roles, sync, city). The answers are in the Decisions table.
2. Created the GitHub repo. First attempt was a private repo `yash-dhanda/nexus`; the team already had an empty repo, **`ASKS2/H-app`**, so everything went there. That is the team repo.
3. Added the README, MIT license, `.gitignore`, the design spec and the pitch PDF. Scaffolded the Flutter project (Android only, package `com.nexus.nexus`).
4. Built the simulation, matching and all three role views. The first test run found a real bug: map pin labels could wrap and overflow the marker. Fixed; analysis clean.
5. Added team rules and CI. CI then failed on every run because `channel: stable` resolved to Flutter 3.50.1, which deprecates `package:flutter/material.dart`. Pinning CI to 3.44.4 fixed it.
6. Redesigned the UI using four anti-AI-slop UI skills as a checklist (none installed). Rendering the screens to PNG and reviewing them found six visual bugs, all fixed.
7. Agreed the architecture (Rust server plus Python tools), wrote the API contract and the SQLite schema first, then built the server and the tools in two parallel Claude Code sessions. A PC interruption stopped both early and zeroed two git files (`.git/HEAD` and a branch ref); both were restored by hand from the reflog and the sessions were restarted.
8. A code review of the server and tools found two important server bugs, both fixed with tests: a stale `pickup` on a handed-over request could push it back to `en_route` and send another patient's ambulance to the wrong hospital, and a lagging WebSocket client replayed up to 1024 older frames after its resync snapshot (a transient replay, not a lasting wrong state). The tools review fixes: bad responses are recorded as failures instead of crashing, CI runs `check_contract.py` against the real server, scores are checked to 1e-6. `check_contract.py` passes all 164 checks against the real server, and the load simulator completed 12 of 12 emergencies on it.
9. The owner removed the branch and pull request rules: everyone now works straight on `main`. Merged branches were deleted. A teammate's branch `ashish-weboage` exists on GitHub but has no commits of its own yet.

## Open items

- **Accept the Android SDK licences** on each dev PC before building: `flutter doctor --android-licenses`. This means agreeing to Google's terms, so a person has to do it.
- **Build and run:** `flutter build apk --release`, install on a phone or emulator, and walk through the 5-step demo.
- **Connect the app to the server:** add a repository layer with two implementations (server over REST and WebSocket, and the existing local simulation as fallback), and make the Dart tests load `shared/test-vectors/` so Dart and Rust give the same rankings.
- **Block force-pushes to `main`** on GitHub (branch protection with no pull request requirement) so nobody can erase a teammate's commits by accident. Needs admin rights on `ASKS2/H-app`; not confirmed.
- **Delete the duplicate private repo** `yash-dhanda/nexus`.
- **Server, minor:** JSON bodies are accepted whatever the `Content-Type`; vitals are accepted after handover; a mistyped `PORT` is silently ignored; SQLite writes happen under the global lock; pin the Rust toolchain in `.github/workflows/server.yml` and add `rust-version` to `server/Cargo.toml`.
- **The matching report leaves probe requests on the server.** Add a stateless matches query (for example `GET /matches?condition=&lat=&lng=`) to `docs/API.md` and the server so `matching_report.py` can stop creating requests.
- **Later:** migrate to Flutter 3.50 and `material_ui` as its own change and bump the pinned version in `ci.yml`.
- **Line endings:** files are committed from Windows and git warns about LF/CRLF. Consider a `.gitattributes` so teammates on other systems do not see noisy diffs.
- **After any PC crash or interruption,** check that `git status` works. Two git files were once zeroed.
- **Ashish's work:** the `ashish-weboage` branch has no commits yet. Ask them to push to `main` (or to that branch).

## Known limitations

- All data is simulated; there are no real hospital or ambulance feeds. Hospital coordinates are approximate and capacities, specialties and bed counts are invented.
- Straight-line movement and ETA, not real road routing. The pitch's "OpenStreetMap routing" is only the map display for now.
- Until the app is connected to the server, it runs on one device with no sync between phones.
- The server has no authentication. It is a LAN demo with simulated data; do not expose it to the internet.
- Not a medical device and must not be used in a real emergency.

Ideas for after the hackathon: live hospital and ambulance feeds, real road routing, accounts and authentication, and a pilot with partner hospitals (the pitch's "Next" and "Then" roadmap stages).

## Repo layout

```
lib/theme.dart   colour, spacing and radius tokens, light and dark themes
lib/models/      Hospital, Ambulance, EmergencyRequest, Vitals, enums
lib/data/        simulated Delhi hospitals and ambulances
lib/services/    geo.dart (distance, ETA), matching.dart (scoring)
lib/state/       NexusStore (simulation and app state) and NexusScope
lib/screens/     role_picker, citizen/ (form, matches, tracking), crew_screen, hospital_screen
lib/widgets/     common.dart (surface, status trace, brief), nexus_map.dart, map_sheet.dart
assets/fonts/    IBM Plex (SIL Open Font License)
test/            geo, matching, store (simulation) and full-flow widget tests
tool/            screenshots_test.dart renders the screens to PNG for design review
server/          Rust server (axum + SQLite): simulation, REST and WebSocket API, persistence
shared/          test vectors (geo and matching) generated from the server
tools/           Python tools: loadsim.py, check_contract.py, matching_report.py, mock_server.py (test double)
docs/            pitch deck, API.md (the contract), design specs
RULES.md         team rules
CLAUDE.md        instructions for Claude Code sessions
```

## License

[MIT](LICENSE)
