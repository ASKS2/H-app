# Team rules

Everyone working on this repo (people and AI assistants like Claude Code) follows these rules. They exist so nobody ever overwrites anybody else's work.

## The one-minute version

1. **Never push to `main`.** Work on your own branch and merge with a pull request (PR).
2. **Pull before you start, and pull again before you push.**
3. **Never force-push.** No `git push --force`, no `git reset --hard` on shared work.
4. **`flutter analyze` and `flutter test` must pass** before you open a PR.
5. **No secrets** in the repo (keys, tokens, passwords, keystores, `.env` files).
6. **Tell your teammate** before big changes to shared files (`lib/models/`, `lib/state/`, `lib/services/`).

## How git sharing works (plain English)

- The repo on GitHub is the shared copy. Your folder on your PC is your own copy.
- **Pull** = download your teammate's latest work into your copy.
- **Push** = upload your work to GitHub.
- Git does not overwrite a teammate's work by accident. Problems only happen if you push to `main` without pulling first, or force-push. Branches and PRs remove both problems.
- A **branch** is your own line of work. Nothing you do on it touches anyone else until you merge it.
- A **pull request** is the request to merge your branch into `main`. GitHub shows exactly what changed.

## One-time setup (each person, each PC)

```powershell
git clone https://github.com/ASKS2/H-app.git
cd H-app
git config pull.rebase false        # pulls always merge, no confusing rebase prompts
git config user.name "Your Name"
git config user.email "you@example.com"
flutter pub get
```

## Every work session

**1. Start from the latest `main`.**

```powershell
git switch main
git pull
```

**2. Make your own branch.** Name it `yourname/what-you-are-doing`.

```powershell
git switch -c yash/crew-screen
```

**3. Work, and commit small and often.** One idea per commit, with a message that says what and why.

```powershell
git add -A
git commit -m "Crew screen: add vitals sheet"
```

**4. Before you push, bring in everyone else's work.**

```powershell
git pull origin main
```

If git reports a **conflict**, see "Conflicts" below. Then run the checks:

```powershell
flutter analyze
flutter test
```

**5. Push your branch (not `main`).**

```powershell
git push -u origin yash/crew-screen
```

**6. Open a pull request** on GitHub (or `gh pr create`). Say what changed and how you tested it. Once checks pass, merge it with **Squash and merge**, then delete the branch.

**7. Pull `main` again** so your PC has the merged result, and start the next branch from there.

## Do and don't

| Do | Don't |
|----|-------|
| Pull before you start and before you push | Push to `main` |
| Keep a branch small and short-lived (hours or a day, not a week) | Leave a branch unmerged for days while `main` moves on |
| Write commit messages that explain the change | Commit with messages like `fix`, `stuff`, `asdf` |
| Run `flutter analyze` and `flutter test` first | Merge a PR with failing checks |
| Ask in chat before editing a file your teammate is working in | Reformat or rename files across the whole project |
| Add tests for new logic (matching, dispatch, status flow) | Commit `build/`, `.dart_tool/`, or `.apk` files |
| Keep the data simulated and labelled as simulated | Add real patient data or real personal details |

## Conflicts

A conflict means you and a teammate changed the same lines. It is normal and fixable.

1. Do not panic and do not delete files.
2. Open the files git lists. Conflicts look like `<<<<<<<`, `=======`, `>>>>>>>`.
3. Keep **both** people's intent: combine the two versions into the correct result, then remove the markers.
4. Run `flutter analyze` and `flutter test`, then `git add -A` and `git commit`.
5. If you are unsure which side is right, **stop and ask your teammate**. Never choose "accept all mine" to make it go away.

## If something goes wrong

- **Pushed to the wrong branch or to `main`?** Tell the team right away. Do not try to fix it with a force-push. A revert commit (`git revert <commit>`) undoes it safely.
- **Lost work?** `git reflog` usually still has it. Ask before running anything destructive.
- **Push rejected ("non-fast-forward")?** Someone pushed first. Run `git pull origin main`, re-check, and push again. Do not force.

## For AI assistants (Claude Code and others)

- Read this file first. These rules apply to you exactly as to a person.
- Work on a branch named `<owner>/<topic>`. Never commit or push to `main`.
- Run `git pull` before starting and `git pull origin main` before pushing.
- Never force-push, never `git reset --hard` or `git clean` on work you did not create, never delete branches you did not create.
- Do not commit anything listed under Secrets below.
- Open a PR instead of merging yourself unless the owner told you to merge.

## Secrets

Never commit: API keys, tokens, passwords, `.env` files, `*.keystore` / `*.jks`, `android/key.properties`, `local.properties`. They are already in `.gitignore`. If one slips in, tell the team immediately. Deleting it in a later commit does not remove it from history, so the key must be revoked.

## Repo layout

```
lib/models/      data classes (Hospital, Ambulance, EmergencyRequest, ...)
lib/data/        simulated Delhi hospitals and ambulances
lib/services/    geo math, ETA, hospital matching and scoring
lib/state/       NexusStore: the shared simulation and app state
lib/screens/     citizen/, crew_screen.dart, hospital_screen.dart, role_picker.dart
lib/widgets/     shared widgets (map, status timeline, patient brief)
test/            unit and widget tests
docs/            pitch deck and design spec
```
