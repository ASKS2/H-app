# Nexus App Design

Date: 2026-11-28
Source: `docs/Nexus_HD-02_Pitch.pdf`
Status: approved and implemented. See [../../PROJECT_CONTEXT.md](../../PROJECT_CONTEXT.md) for the current state.

## Goal

An Android app that coordinates an emergency end to end: request, hospital match, ambulance dispatch, patient-brief handoff and live status tracking.

## Decisions

| Question | Decision |
|----------|----------|
| Platform | Android phone app, built with Flutter |
| Roles | Citizen, ambulance crew and hospital, in one app with a role picker |
| Data and sync | One device, everything simulated in-app (works offline) |
| City | Delhi NCR |
| Map | OpenStreetMap tiles via `flutter_map`, with a plain grid fallback if tiles fail to load |

## Screens

- **Role picker.** All roles read the same live data, so switching roles shows the same patient brief.
- **Citizen**
  - Request form: condition (cardiac, stroke, accident/trauma, burns, breathing, maternity, other), severity (critical, serious, stable), patient name, age, notes. Location from GPS, or tap the map if GPS is unavailable.
  - Matches: about 10 simulated Delhi hospitals ranked by score. The score breakdown can be expanded.
  - Dispatch: the nearest available ambulance is assigned automatically.
  - Live tracking: map with moving ambulance, both ETAs and the status timeline.
- **Crew.** Current job, patient brief, route, button to advance status, option to add vitals (shown on the hospital screen).
- **Hospital.** Pick which hospital you are. See incoming patients, brief and ETA countdown. Adjust free beds with +/-. Mark a patient as handed over.

## Internals

- **Simulation engine.** About 15 ambulances across Delhi and hospital bed counts that drift over time. Ticks once per second.
- **Speed control.** 1x, 5x, 20x so a trip finishes quickly on stage.
- **Hospital score.** ETA 40%, specialty match 30%, free beds 30%. Hospitals with no free beds or the wrong specialty rank last.
- **ETA.** Straight-line distance x 1.4 for road factor, at an assumed Delhi traffic speed.
- **Status flow.** Requested, Dispatched, En route, Arrived, Handed over.
- **Data layer.** One in-memory store shared by all screens, with hospital, ambulance and map sources behind separate interfaces so live feeds can replace the simulation.

## Error handling

- No GPS: pick the location on the map.
- No ambulance free: the request is queued and shows "waiting for unit".
- No internet: grid map instead of tiles, everything else keeps working.

## Testing

- Unit tests: scoring, ETA, dispatch, status transitions.
- Widget test: the full citizen flow.
- Release APK build, then a run on an emulator or phone.

## Out of scope for the prototype

Real hospital and ambulance feeds, user accounts, multi-device sync (the pitch's Node.js + WebSockets stack), real medical data.
