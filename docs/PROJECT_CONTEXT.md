# Project context

Everything decided and done so far, so a new teammate or a new Claude Code session can pick up without the original chat. Keep this file current: when a decision or the status changes, update it in the same pull request.

Last updated: 2026-11-28

## What this is

**Nexus** is a hackathon prototype (HD-02): an Android app that coordinates an emergency end to end, from the first request to the hospital handoff. The source of truth for the idea is the pitch deck, [`Nexus_HD-02_Pitch.pdf`](Nexus_HD-02_Pitch.pdf). Tagline: *Right hospital. Right ambulance. Right now.*

The pitch's problem statement: hospital search is guesswork, ambulance data is siloed, and hospitals learn a patient's condition only on arrival. Its solution is four steps (Request, Match, Dispatch, Handoff), six capabilities, and a five-step live demo flow (Report emergency, Review matches, Dispatch unit, Share patient brief, Track to handover).

## Decisions

These were chosen with the project owner during design. Change them only on purpose and update this table.

| Question | Decision | Why |
|----------|----------|-----|
| "App, not website" | **Android app built with Flutter** | The pitch's proposed stack was a React web app; the owner wanted an installable app instead. Flutter and the Android SDK were already on the dev PC. |
| Which roles? | **All three in one app** (citizen, ambulance crew, hospital) with a role picker | Lets one device run the whole 5-step demo. All roles read the same data, so the patient brief is visibly shared. |
| Live multi-device sync? | **No. One device, everything simulated in-app** | Works offline and cannot break on venue Wi-Fi. The pitch's Node.js + WebSockets server is out of scope for the prototype. |
| City | **Delhi NCR** | Real hospital names and approximate locations; capacities and specialties are invented. |
| Map | **OpenStreetMap tiles via `flutter_map`**, with a plain grid fallback | Matches the pitch's "OpenStreetMap routing" line. Needs internet for tiles only; markers and routes still show on the grid without it. No API key or billing. |
| Team workflow | **Branches + pull requests; merging your own PR is allowed** (no required approval) | Prevents anyone overwriting anyone. See [`../RULES.md`](../RULES.md). |
| Rules scope | **General rules only**, no per-person ownership of screens | Teammates coordinate in chat before touching shared files. |
| License | MIT | Default for a hackathon project; easy to change. |

## How the app works

**One shared in-memory world** (`lib/state/nexus_store.dart`, `NexusStore`) holds the hospitals, ambulances and requests. All three role views read and write it, which is why the crew and hospital see exactly what the citizen entered.

- **Simulation tick:** every 250 ms the world advances by `0.25 x speed` simulated seconds. Speed is 1x, 5x (default) or 20x, set with the chip in the app bar, so a long trip finishes quickly on stage.
- **Ambulances:** 15 simulated units across Delhi. Idle units wander; every fifth starts "busy" on another call and later frees up; idle units also randomly take other calls. They move in a straight line at 30 km/h divided by a 1.4 road factor, so travel time matches the ETA shown.
- **ETA:** straight-line distance x 1.4 (road factor) / 30 km/h (`lib/services/geo.dart`).
- **Hospitals:** 11 simulated hospitals; free beds drift +/-1 about every 25 simulated seconds. Dispatching reserves one bed. The hospital view has +/- buttons to change free beds.
- **Hospital scoring** (`lib/services/matching.dart`): ETA 40% + specialty 30% + free beds 30%. ETA scores 0 at 45 minutes or more; beds score full at 8 or more free. Hospitals that lack the specialty or have zero free beds are marked unsuitable and always rank below suitable ones. "Other" emergencies match every hospital.
- **Dispatch:** the nearest available ambulance is assigned automatically. If none is free, the request is queued ("waiting for unit"), critical requests are served before serious before stable, and it is assigned as soon as a unit frees up.
- **Status flow:** Requested, Dispatched (unit heading to patient), En route (patient on board, heading to hospital), Arrived, Handed over. The unit auto-confirms pickup after 15 simulated seconds at the patient, or the crew taps "Patient on board" sooner. The hospital taps "Mark handed over" once the unit has arrived; that frees the ambulance.
- **Crew vitals:** the crew can add heart rate, blood pressure, SpO2 and a note. They appear on the shared brief for the hospital.
- **GPS:** the request form can use the phone's GPS. If the phone is more than 60 km from Delhi (or permission is denied), the pin stays in Delhi and the user taps the map to move it.

## Code map

```
lib/models/      Hospital, Ambulance, EmergencyRequest, Vitals, enums
lib/data/        simulated Delhi hospitals and ambulances
lib/services/    geo.dart (distance, ETA), matching.dart (scoring)
lib/state/       NexusStore (simulation + app state) and NexusScope
lib/screens/     role_picker, citizen/ (form, matches, tracking), crew_screen, hospital_screen
lib/widgets/     common.dart (panels, timeline, brief), nexus_map.dart
test/            geo, matching, store (simulation) and full-flow widget tests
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
9. Wrote this file.

## Status

- Done and verified: simulation and scoring logic, all three roles, 32 passing tests, clean analysis.
- Not done: no APK has been built, and the app has not been run on an emulator or a real phone. The UI has only been exercised by widget tests, not looked at on a screen.
- Not verified: the CI workflow (`.github/workflows/ci.yml`) has not run on GitHub yet.

## Open items

- **Accept Android SDK licences** on each dev PC before building: `flutter doctor --android-licenses`. This means agreeing to Google's terms, so it has to be done by a person.
- **Build and run:** `flutter build apk --release`, then install on a phone or emulator and walk through the 5-step demo.
- **Turn on branch protection for `main`** (require a pull request, block force-pushes; no required approvals). Needs admin rights on `ASKS2/H-app`. The owner was asked to grant them.
- **Delete the duplicate private repo** `yash-dhanda/nexus`.
- **Confirm CI passes** on the first pull request. If it fails only because of the Flutter version, pin `flutter-version` in `ci.yml` to match `pubspec.yaml`.
- Line endings: files are committed from Windows and git warns about LF/CRLF. Consider adding a `.gitattributes` so teammates on other systems do not see noisy diffs.
- Hospital coordinates are approximate. Capacities, specialties and bed counts are invented.

## Known limitations

- All data is simulated; there are no real hospital or ambulance feeds. This is stated in the app and the README.
- Straight-line movement and ETA, not real road routing. The pitch's "OpenStreetMap routing" is only the map display for now.
- One device only: no sync between phones.
- Not a medical device and must not be used in a real emergency.

## Ideas for after the hackathon

Live hospital and ambulance feeds, real road routing, the Node.js + WebSockets backend from the pitch for multi-device sync, accounts, and a pilot with partner hospitals (the pitch's "Next" and "Then" roadmap stages).
