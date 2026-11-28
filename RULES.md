# Team rules

Everyone works straight on `main`. No branches, no pull requests, no approvals. These few rules keep it from going wrong.

## The rules

1. **Pull before you start and again before you push.** `git pull`
2. **Never force-push or rewrite shared history.** No `git push --force`, no `git reset --hard` on pushed work. This is the one thing that can erase a teammate's work.
3. **Check it works, then push.** Run what you touched: `flutter analyze` and `flutter test` for the app, `cargo fmt`, `cargo clippy` and `cargo test` in `server/`, `pytest` in `tools/`. Push small and often.
4. **No secrets** in the repo: keys, tokens, passwords, keystores, `.env` files. They are already in `.gitignore`.
5. **Tell your teammate** before editing the same file at the same time, especially the shared ones: `docs/API.md`, `lib/models/`, `lib/state/`, `lib/services/`, `server/src/world.rs`.
6. **Update `README.md`** when a decision or the status changes. It holds the decisions, status and open items.

## Every work session

```powershell
git pull                      # start from the latest
# ... work, then check it ...
git add -A
git commit -m "What changed and why"
git pull                      # again, in case a teammate pushed meanwhile
git push
```

If `git push` says "rejected" or "non-fast-forward", someone pushed first. Run `git pull`, fix any conflict, and push again. Never force.

## One-time setup (each person, each PC)

```powershell
git clone https://github.com/ASKS2/H-app.git
cd H-app
git config pull.rebase false        # pulls always merge, no confusing rebase prompts
git config user.name "Your Name"
git config user.email "you@example.com"
flutter pub get
```

## Conflicts

A conflict means you and a teammate changed the same lines. It is normal.

1. Do not delete files and do not panic.
2. Open the files git lists. Conflicts look like `<<<<<<<`, `=======`, `>>>>>>>`.
3. Keep **both** people's intent: combine the two versions, then remove the markers.
4. Run the checks, then `git add -A` and `git commit`.
5. If you are unsure which side is right, ask your teammate. Never pick "accept all mine" just to make it go away.

## If something goes wrong

- **Pushed something broken?** Fix it with a new commit, or undo it with `git revert <commit>`. Do not force-push.
- **Lost work?** `git reflog` usually still has it. Ask before running anything destructive.

## For AI assistants (Claude Code and others)

The same rules apply to you. Pull before you start and before you push, never force-push, never `git reset --hard` or `git clean` on work you did not create, and never commit secrets. Commit and push to `main` when the checks pass.

## Repo layout

```
lib/models/      data classes (Hospital, Ambulance, EmergencyRequest, ...)
lib/data/        simulated Delhi hospitals and ambulances
lib/services/    geo math, ETA, hospital matching and scoring
lib/state/       NexusStore: the shared simulation and app state
lib/screens/     citizen/, crew_screen.dart, hospital_screen.dart, role_picker.dart
lib/widgets/     shared widgets (map, status trace, patient brief)
server/          Rust server (axum + SQLite)
tools/           Python tools (load simulator, contract checker, matching report)
shared/          test vectors shared by the app and the server
test/            Flutter unit and widget tests
docs/            pitch deck, API contract, design specs, project context
```
