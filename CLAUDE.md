# Nexus: instructions for Claude Code

Read [RULES.md](RULES.md) before doing anything and follow it. In short:

- Never commit or push to `main`. Use a branch named `<owner>/<topic>` and open a pull request.
- `git pull` before starting, `git pull origin main` before pushing. Never force-push.
- Run `flutter analyze` and `flutter test` before pushing. Both must pass.

Then read [docs/PROJECT_CONTEXT.md](docs/PROJECT_CONTEXT.md). It records every decision made so far, how the app works, what is done and what is still open. Update it in the same pull request whenever a decision or the status changes.

## Project

Nexus is a Flutter Android app (hackathon prototype) for emergency response and hospital coordination. It runs on **simulated data** around Delhi NCR. The design is in `docs/superpowers/specs/` and the pitch is `docs/Nexus_HD-02_Pitch.pdf`.

- One shared in-memory store (`lib/state/nexus_store.dart`) drives three role views: citizen, crew, hospital.
- Hospital score: ETA 40%, specialty 30%, free beds 30% (`lib/services/matching.dart`).
- Status flow: Requested, Dispatched, En route, Arrived, Handed over.
- Keep widget tests free of network: use `NexusStore(useMapTiles: false, autoStart: false)`.
