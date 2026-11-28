# Nexus: instructions for Claude Code

Read [RULES.md](RULES.md) before doing anything and follow it. In short:

- Never commit or push to `main`. Use a branch named `<owner>/<topic>` and open a pull request.
- `git pull` before starting, `git pull origin main` before pushing. Never force-push.
- Run `flutter analyze` and `flutter test` before pushing. Both must pass.

## UI rules

Follow [docs/superpowers/specs/2026-11-28-nexus-ui-redesign-design.md](docs/superpowers/specs/2026-11-28-nexus-ui-redesign-design.md): colours, spacing and radii come from `lib/theme.dart` (`context.nx`, `Sp`, `Rad`); IBM Plex fonts; no tracked uppercase labels, pills, gradients or shadows; colour only where it carries meaning. To review a UI change, render it with `flutter test tool/screenshots_test.dart` (set `SHOTS_DIR`) and look at the PNGs in both themes.

## Project

Nexus is a Flutter Android app (hackathon prototype) for emergency response and hospital coordination. It runs on **simulated data** around Delhi NCR. The design is in `docs/superpowers/specs/` and the pitch is `docs/Nexus_HD-02_Pitch.pdf`.

- One shared in-memory store (`lib/state/nexus_store.dart`) drives three role views: citizen, crew, hospital.
- Hospital score: ETA 40%, specialty 30%, free beds 30% (`lib/services/matching.dart`).
- Status flow: Requested, Dispatched, En route, Arrived, Handed over.
- Keep widget tests free of network: use `NexusStore(useMapTiles: false, autoStart: false)`.
