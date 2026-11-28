# Nexus: instructions for Claude Code

Read [RULES.md](RULES.md) before doing anything and follow it. In short:

- Everyone works straight on `main`: no branches, no pull requests.
- `git pull` before starting and again before pushing. Never force-push.
- Run the checks for what you touched before pushing: `flutter analyze` and `flutter test` (app), `cargo fmt`, `cargo clippy` and `cargo test` (`server/`), `pytest` (`tools/`).

Then read [README.md](README.md). It is the single place for everything: every decision made so far, how the app, server and tools work, how to run them, what is done and what is still open. Update it in the same commit whenever a decision or the status changes.

## UI rules

Follow [docs/superpowers/specs/2026-11-28-nexus-ui-redesign-design.md](docs/superpowers/specs/2026-11-28-nexus-ui-redesign-design.md): colours, spacing and radii come from `lib/theme.dart` (`context.nx`, `Sp`, `Rad`); IBM Plex fonts; no tracked uppercase labels, pills, gradients or shadows; colour only where it carries meaning. To review a UI change, render it with `flutter test tool/screenshots_test.dart` (set `SHOTS_DIR`) and look at the PNGs in both themes.

## Project

Nexus is a Flutter Android app (hackathon prototype) for emergency response and hospital coordination. It runs on **simulated data** around Delhi NCR. The design is in `docs/superpowers/specs/` and the pitch is `docs/Nexus_HD-02_Pitch.pdf`.

- One shared in-memory store (`lib/state/nexus_store.dart`) drives three role views: citizen, crew, hospital.
- Hospital score: ETA 40%, specialty 30%, free beds 30% (`lib/services/matching.dart`).
- Status flow: Requested, Dispatched, En route, Arrived, Handed over.
- Keep widget tests free of network: use `NexusStore(useMapTiles: false, autoStart: false)`.
- A Rust server (`server/`) and Python tools (`tools/`) are built against the contract in [docs/API.md](docs/API.md). That file is the source of truth for the app, the server and the tools: tell your teammate before changing it and keep all three in step.
