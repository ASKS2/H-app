# Nexus

**Smart Emergency Response & Hospital Coordination**
*Right hospital. Right ambulance. Right now.*

Nexus is an Android app that coordinates an emergency end to end, from the first request to the hospital handoff. It was designed for the HD-02 hackathon; the pitch deck is in [`docs/Nexus_HD-02_Pitch.pdf`](docs/Nexus_HD-02_Pitch.pdf).

> **Status:** the Flutter app is built (all three roles, simulated Delhi data) and its unit and widget tests pass. An Android APK build and a run on a real device are still to be done.
>
> **Working in a team?** Read [RULES.md](RULES.md) first. Everyone works straight on `main`: pull before you push, never force-push.
>
> **New here?** [docs/PROJECT_CONTEXT.md](docs/PROJECT_CONTEXT.md) has every decision made so far, how the app works, and what is still open.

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

## Planned features

- **Emergency request:** form with condition, severity and GPS location.
- **Hospital selection:** scored by distance, free beds, specialty and ETA.
- **Ambulance status:** live status of nearby units (simulated).
- **Travel estimates:** ETA to the patient and to the chosen hospital.
- **Information sharing:** crew and hospital see the same patient brief.
- **Status tracking:** the five-step status flow above.

## Three roles, one app

A role picker switches between the three views, so the full demo runs on a single device:

- **Citizen:** reports the emergency, reviews matches, tracks the ambulance.
- **Ambulance crew:** sees the job and patient brief, advances the status, adds vitals.
- **Hospital:** sees incoming patients and ETAs, adjusts free beds, marks handover.

## Design

Dark and light themes that follow the phone setting, IBM Plex Sans and Mono, a 4px spacing grid, and colour only where it means something (red patient, teal ambulance, blue hospital). The rules and the reasoning are in [docs/superpowers/specs/2026-11-28-nexus-ui-redesign-design.md](docs/superpowers/specs/2026-11-28-nexus-ui-redesign-design.md). Fonts are bundled under the SIL Open Font License.

To render the screens to PNG without a device: `$env:SHOTS_DIR = "build/shots"; flutter test tool/screenshots_test.dart`.

## Tech

- Flutter (Android first)
- OpenStreetMap tiles via `flutter_map`
- In-memory simulation engine (ambulances, hospital beds, ETA), with a 1x / 5x / 20x speed control for demos
- Simulated Delhi NCR hospitals and ambulances. **All data is simulated.** Production would swap in live hospital and ambulance feeds.

The full design is in [`docs/superpowers/specs/`](docs/superpowers/specs/).

## Demo flow

1. Report emergency
2. Review matches
3. Dispatch unit
4. Share patient brief
5. Track to handover

## Getting started

Requires Flutter 3.44+ and the Android SDK.

```powershell
flutter doctor --android-licenses   # one time
flutter pub get
flutter analyze
flutter test
flutter run                         # on an emulator or connected phone
flutter build apk --release         # builds build/app/outputs/flutter-apk/app-release.apk
```

The map needs internet for OpenStreetMap tiles. Without it the map falls back to a plain grid and everything else still works. GPS is optional: if you are outside Delhi (or deny permission), tap the map to place the patient pin.

## Disclaimer

Nexus is a hackathon prototype running on simulated data. It is **not** a medical device and must not be used for real emergencies. In a real emergency, call your local emergency number.

## License

[MIT](LICENSE)
