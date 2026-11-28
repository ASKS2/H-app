# Project context

Everything decided and done so far, so a new teammate or a new Claude Code session can pick up without the original chat. Keep this file current: when a decision or the status changes, update it in the same pull request.

Last updated: 2026-11-28

## What this is

**Nexus** is a hackathon prototype (HD-02): an Android app that coordinates an emergency end to end, from the first request to the hospital handoff. The source of truth for the idea is the pitch deck, [`Nexus_HD-02_Pitch.pdf`](Nexus_HD-02_Pitch.pdf). Tagline: *Right hospital. Right ambulance. Right now.*

The pitch's problem statement: hospital search is guesswork, ambulance data is siloed, and hospitals learn a patient's condition only on arrival. Its solution is four steps (Request, Match, Dispatch, Handoff), six capabilities, and a five-step live demo flow (Report emergency, Review matches, Dispatch unit, Share patient brief, Track to handover).

## Decisions

These were chosen with the project owner. Change them only on purpose and update this table.

| Question | Decision | Why |
|----------|----------|-----|
| "App, not website" | **Android app built with Flutter** | The pitch's proposed stack was a React web app; the owner wanted an installable app instead. Flutter and the Android SDK were already on the dev PC. |
| Which roles? | **All three in one app** (citizen, ambulance crew, hospital) with a role picker | Lets one device run the whole 5-step demo. All roles read the same data, so the patient brief is visibly shared. |
| Live multi-device sync? | **Yes, through a server, with the in-app simulation kept as an offline fallback.** | The first design was one device only (works offline, cannot break on venue Wi-Fi). The owner then asked for a real backend, so several phones stay in sync live as on the pitch's architecture slide. The offline fallback keeps the demo safe on bad Wi-Fi. |
| Backend | **Rust (axum + tokio) with SQLite**, REST plus one WebSocket | The owner asked for serious languages (Rust, SQL, Python, TypeScript). Rust was chosen for the server: fast, one small binary, and the owner already builds Rust projects. SQLite means no database server to install. |
| Python | **Tools only** (`tools/`): load simulator, contract checker, matching report | Python talks to the server over HTTP and WebSocket and never imports server code. |
| TypeScript | **Not used for now** | The backend is Rust. Revisit if a web admin view is wanted. |
| City | **Delhi NCR** | Real hospital names and approximate locations; capacities and specialties are invented. |
| Map | **OpenStreetMap tiles via `flutter_map`**, with a plain grid fallback | Matches the pitch's "OpenStreetMap routing" line. Needs internet for tiles only; markers and routes still show on the grid without it. No API key or billing. |
| Look | **IBM Plex Sans and Mono, dark and light themes following the phone**, neutral chrome, colour only for meaning | A redesign applying anti-AI-slop UI rules. See [the UI spec](superpowers/specs/2026-11-28-nexus-ui-redesign-design.md). |
| Team workflow | **Branches + pull requests; merging your own PR is allowed** (no required approval) | Prevents anyone overwriting anyone. See [`../RULES.md`](../RULES.md). |
| Rules scope | **General rules only**, no per-person ownership of screens | Teammates coordinate in chat before touching shared files. |
| Contract | [`API.md`](API.md) is the single source of truth for the app, the server and the tools | Three codebases depend on it. Change it by pull request and keep all three in step. |
| License | MIT | Default for a hackathon project; easy to change. |

## How the app works

**One shared in-memory world** (`lib/state/nexus_store.dart`, `NexusStore`) holds the hospitals, ambulances and requests. All three role views read and write it, which is why the crew and hospital see exactly what the citizen entered. The Rust server reproduces these same rules (see [`API.md`](API.md)); connecting the app to it is not done yet.

- **Simulation tick:** every 250 ms the world advances by `0.25 x speed` simulated seconds. Speed is 1x, 5x (default) or 20x, set with the speed button in the app bar, so a long trip finishes quickly on stage.
- **Ambulances:** 15 simulated units across Delhi. Idle units wander; every fifth starts "busy" on another call and later frees up; idle units also randomly take other calls. They move in a straight line at 30 km/h divided by a 1.4 road factor, so travel time matches the ETA shown.
- **ETA:** straight-line distance x 1.4 (road factor) / 30 km/h (`lib/services/geo.dart`).
- **Hospitals:** 11 simulated hospitals; free beds drift +/-1 about every 25 simulated seconds. Dispatching reserves one bed. The hospital view has +/- buttons to change free beds.
- **Hospital scoring** (`lib/services/matching.dart`): ETA 40% + specialty 30% + free beds 30%. ETA scores 0 at 45 minutes or more; beds score full at 8 or more free. Hospitals that lack the specialty or have zero free beds are marked unsuitable and always rank below suitable ones. "Other" emergencies match every hospital.
- **Dispatch:** the nearest available ambulance is assigned automatically. If none is free, the request is queued ("waiting for unit"), critical requests are served before serious before stable, and it is assigned as soon as a unit frees up.
- **Status flow:** Requested, Dispatched (unit heading to patient), En route (patient on board, heading to hospital), Arrived, Handed over. The unit auto-confirms pickup after 15 simulated seconds at the patient, or the crew taps "Patient on board" sooner. The hospital taps "Mark handed over" once the unit has arrived; that frees the ambulance.
- **Crew vitals:** the crew can add heart rate, blood pressure, SpO2 and a note. They appear on the shared brief for the hospital.
- **GPS:** the request form can use the phone's GPS. If the phone is more than 60 km from Delhi (or permission is denied), the pin stays in Delhi and the user taps the map to move it.

## Design

Neutral blue-black chrome from the pitch deck in dark mode, a light theme for sunlight. Colour carries meaning only: red patient, teal ambulance, blue hospital, severity dots, and one red accent for the primary action. A heartbeat trace is the product mark and the status progress line. Tracking and the crew job are a full-screen map with a draggable bottom sheet. Tokens live in `lib/theme.dart`. The rules, the reasoning, and the review process are in [`superpowers/specs/2026-11-28-nexus-ui-redesign-design.md`](superpowers/specs/2026-11-28-nexus-ui-redesign-design.md).

## Code map

```
lib/theme.dart   colour, spacing and radius tokens, light and dark themes
lib/models/      Hospital, Ambulance, EmergencyRequest, Vitals, enums
lib/data/        simulated Delhi hospitals and ambulances
lib/services/    geo.dart (distance, ETA), matching.dart (scoring)
lib/state/       NexusStore (simulation + app state) and NexusScope
lib/screens/     role_picker, citizen/ (form, matches, tracking), crew_screen, hospital_screen
lib/widgets/     common.dart (surface, status trace, brief), nexus_map.dart, map_sheet.dart
assets/fonts/    IBM Plex (SIL Open Font License)
test/            geo, matching, store (simulation) and full-flow widget tests
tool/            screenshots_test.dart renders the screens to PNG for design review
docs/API.md      the contract between app, server and tools
server/          Rust server (migrations/0001_init.sql is on main; the crate is in progress)
shared/          test vectors shared by the Dart app and the Rust server (in progress)
tools/           Python tools (in progress)
```

Tests avoid the network: build the store with `NexusStore(useMapTiles: false, autoStart: false)` and advance time with `store.tick(seconds)`.

## History (2026-11-28)

1. Read the latest download, `Nexus_HD-02_Pitch.pdf`, and asked design questions (platform, roles, sync, city). Answers are in the Decisions table.
2. Checked the dev PC: Flutter 3.44.4, Android SDK present, Android licences not yet accepted.
3. Created the GitHub repo. First attempt: a private repo `yash-dhanda/nexus`. The team already had an empty repo, **`ASKS2/H-app`**, so everything was pushed there instead. That is the team repo. The private duplicate should be deleted (see open items).
4. Added README, MIT license, `.gitignore`, the design spec and the pitch PDF.
5. Scaffolded the Flutter project (Android only, package `com.nexus.nexus`) and added `flutter_map`, `latlong2`, `geolocator`. Added INTERNET and location permissions to the Android manifest.
6. Built the simulation, matching, and all three role views.
7. Wrote tests and ran them. First run found a real bug: map pin labels could wrap and overflow the marker (seen with the longest label, "DL-AMB-01"). Fixed by giving the marker more room and forcing the label onto one line. All 32 tests then passed and `flutter analyze` is clean.
8. Added the team workflow: `RULES.md`, `CLAUDE.md` (so Claude Code sessions follow the rules), a PR template, and a CI workflow that runs `flutter analyze` and `flutter test`.
9. Wrote this file (PR #1).
10. The owner asked for a better-looking UI and for Rust, SQL, Python and TypeScript to be used. Read four anti-AI-slop UI skills as a checklist (none installed), agreed a design direction, then redesigned the whole UI (PR #3, merged). Rendering the screens to PNG and reviewing them found six visual bugs, all fixed.
11. Agreed the architecture: Rust server plus Python tools. Wrote the API contract and the SQLite schema first so the pieces can be built in parallel (PR #2, merged).
12. Started two parallel Claude Code sessions in separate git worktrees on the owner's PC: the Rust server (`yash/rust-server`) and the Python tools (`yash/python-tools`). A PC interruption stopped both early and wiped two git files (`.git/HEAD` and one branch ref were filled with zero bytes). Both were restored by hand from the reflog, `git fsck` is clean, and both sessions were restarted.
13. CI failed on every PR and on `main`: `subosito/flutter-action` with `channel: stable` resolved to Flutter 3.50.1, which deprecates `package:flutter/material.dart`, and `flutter analyze` fails on the 16 info-level issues. The code is clean on 3.44.4. PR #4 pins CI to 3.44.4.

## Status

- **On `main`:** the Flutter app (simulation, scoring, all three roles, redesigned UI, 32 passing tests, clean analysis on Flutter 3.44.4), the API contract and SQLite schema, the team rules.
- **In progress:** PR #4 (CI pin). The Rust server and the Python tools, each in its own session and branch. None of their code is on `main` yet.
- **Not done:** connecting the app to the server (with the built-in simulation as an offline fallback), shared Dart/Rust test vectors checked on both sides, an APK build, a run on an emulator or a real phone.
- **Not verified:** CI has not passed yet (see history item 13). The UI was reviewed from rendered PNGs with the grid map; real OpenStreetMap tiles in dark mode, large font sizes and screen-reader order have not been checked on a device.

## Open items

- **Accept Android SDK licences** on each dev PC before building: `flutter doctor --android-licenses`. This means agreeing to Google's terms, so it has to be done by a person.
- **Build and run:** `flutter build apk --release`, then install on a phone or emulator and walk through the 5-step demo.
- **Turn on branch protection for `main`** (require a pull request, block force-pushes; no required approvals). Needs admin rights on `ASKS2/H-app`. The owner asked `ASKS2` to grant them; not confirmed.
- **Delete the duplicate private repo** `yash-dhanda/nexus`.
- **Merge PR #4**, then confirm CI is green. Later, migrate to Flutter 3.50 and `material_ui` as its own change and bump the pinned version in `ci.yml`.
- **Connect the app to the server:** add a repository layer with two implementations (server over REST and WebSocket, and the existing local simulation as fallback). Share test vectors in `shared/test-vectors/` so Dart and Rust give the same rankings.
- Line endings: files are committed from Windows and git warns about LF/CRLF. Consider adding a `.gitattributes` so teammates on other systems do not see noisy diffs.
- After any PC crash or interruption, check that `git status` works in each worktree. Two git files were once zeroed (see history item 12).
- Hospital coordinates are approximate. Capacities, specialties and bed counts are invented.

## Known limitations

- All data is simulated; there are no real hospital or ambulance feeds. This is stated in the app and the README.
- Straight-line movement and ETA, not real road routing. The pitch's "OpenStreetMap routing" is only the map display for now.
- Until the app is connected to the server, it runs on one device with no sync between phones.
- The server has no authentication. It is a LAN demo with simulated data; do not expose it to the internet.
- Not a medical device and must not be used in a real emergency.

## Ideas for after the hackathon

Live hospital and ambulance feeds, real road routing, accounts and authentication, and a pilot with partner hospitals (the pitch's "Next" and "Then" roadmap stages).
