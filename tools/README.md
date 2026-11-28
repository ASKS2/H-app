# Nexus Python tools

Command-line tools that talk to a Nexus server **only over HTTP and WebSocket**, as described in
[`docs/API.md`](../docs/API.md). They never import server code, so they work the same against the
real Rust server and against the mock in this folder.

| Tool | What it does |
|------|--------------|
| `loadsim.py` | Load simulator: fires fake emergencies and prints completed/queued counts, API latency p50/p95/max, dispatch-to-handover time in simulated seconds, and WebSocket events per type. |
| `check_contract.py` | Conformance checker: calls every endpoint, validates bodies against `schemas/`, checks the 404/409 (and a few 400) cases, scoring maths and WebSocket events. **Exits non-zero on any mismatch**, so it can run in CI. |
| `matching_report.py` | Analyses hospital matching over a grid of Delhi points and every condition. Writes `out/matching_report.md` and `out/matching_report.csv`. |
| `mock_server.py` | **Test double, not the real server.** A stdlib-only fake of the contract used by the tests and for trying the tools without Rust. |
| `schemas/*.json` | JSON Schema (2020-12) for each object in the contract and each WebSocket event. |

> **These tools write to the server they target.** They create requests, dispatch them (reserving beds
> and tying up ambulances), change bed counts and the sim speed. Point them at a development
> instance, and restart it (or reset its database) afterwards if you want a clean state.

## Setup (Windows PowerShell)

Needs Python 3.12 or newer. Everything lives in a virtual environment, nothing is installed globally.

```powershell
cd tools
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r requirements-dev.txt
```

If PowerShell refuses to run `Activate.ps1` ("running scripts is disabled"), either allow it for this
window only with `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass`, or skip activation and
call the venv's Python directly: `.\.venv\Scripts\python.exe loadsim.py ...`.

Dependencies: `httpx`, `websockets` and `jsonschema` (JSON Schema validation, needed by
`check_contract.py`); `requirements-dev.txt` adds `pytest`. Everything else is the standard library.

On macOS or Linux use `python3 -m venv .venv` and `source .venv/bin/activate`.

## Run the tests (no server, no network)

```powershell
cd tools
python -m pytest
```

The tests start `mock_server.py` on an ephemeral `127.0.0.1` port and run every tool against it. They
also check that `check_contract.py` really fails when the mock is told to break the contract
(`--fault bad_state | no_conflict | bad_order`). CI runs the same thing: `.github/workflows/tools.yml`.

## Try the tools against the mock

```powershell
# terminal 1: the fake server (a test double!). 0.05 s ticks make the simulation 5x faster than real time.
python mock_server.py --port 8080 --tick-interval 0.05

# terminal 2:
python check_contract.py --base-url http://localhost:8080
python loadsim.py --base-url http://localhost:8080 --count 20 --rate 5 --speed 20
python matching_report.py --base-url http://localhost:8080 --grid 6
```

## Point the tools at the real Rust server

1. Start the server in its own terminal (default port 8080; see `docs/API.md`):

   ```powershell
   cd server
   cargo run
   ```

2. From `tools/` (venv active), run the tools with `--base-url` set to it. `http://localhost:8080` is the default,
   so `--base-url` only matters for another host or port, for example a phone on the LAN:

   ```powershell
   python check_contract.py --base-url http://localhost:8080
   python loadsim.py        --base-url http://localhost:8080 --count 50 --rate 2 --speed 20
   python matching_report.py --base-url http://localhost:8080 --grid 8
   ```

3. Run `check_contract.py` first. If it fails, the other tools' numbers cannot be trusted.

### `check_contract.py`

Prints one line per failed check and a summary; add `-v` to list every check. Exit codes: `0` all
passed, `1` at least one check failed, `2` server unreachable.

| Option | Meaning |
|--------|---------|
| `--base-url` | Server root (default `http://localhost:8080`). |
| `--ws-url` | Full WebSocket URL if it is not `<base>/api/v1/ws` (see *Contract notes*). |
| `--no-lifecycle` | Skip the slow part that walks one request through pickup, arrival and handover. Takes seconds instead of up to a few minutes on the real server (sim speed 5, then 20). |
| `--lifecycle-timeout` | Real seconds allowed for that walk (default 300). |
| `--skip-inferred` | Leave out checks marked *inferred* (behaviour the contract only implies; see below). |

A CI step against a freshly started server looks like: `python check_contract.py --base-url http://localhost:8080 --lifecycle-timeout 400`.

### `loadsim.py`

| Option | Meaning |
|--------|---------|
| `--count N` | Number of emergencies (default 10). |
| `--rate R` | New emergencies per second (default 1). |
| `--speed {1,5,20}` | Set the sim speed with `PUT /sim` before starting. Use `20` unless you enjoy waiting. |
| `--vitals-prob P` | Chance of posting vitals per emergency (default 0.5). |
| `--timeout S` | Real seconds before an emergency is given up as timed out (default 900). |
| `--seed N`, `--json-out FILE` | Repeatable runs, and a machine-readable summary. |

Reading the summary: *queued* counts requests that were ever `waiting_for_unit` (the 15-unit fleet,
3 of them busy, runs out quickly at high `--rate`). *Dispatch to handover (simulated)* is real seconds
multiplied by the sim speed, because 250 ms of real time advances `0.25 x speed` simulated seconds. The
server's speed is left at `--speed` afterwards. Exit code is `1` if any emergency errored or timed out.

### `matching_report.py`

`--grid N` sets points per side (default 6, so 36 points x 7 conditions = 252 probe requests; they are
never dispatched, so no beds are used, but they stay on the server). `--condition cardiac` (repeatable)
limits conditions, `--out-dir` changes `tools/out`. "Wins" means the first *suitable* match, i.e. the
hospital the apps would recommend; "no suitable hospital" means no hospital has both the specialty and a
free bed. With the seeded beds that never happens, so drain beds with
`PATCH /hospitals/{id}/beds` to see it.

## Contract notes (ambiguities found while building these tools)

`docs/API.md` is the source of truth, and where it is silent the tools had to pick a reading. Those
readings are listed here so the contract can be tightened. Checks that rest on a reading rather than on
the text are marked *inferred* in the checker output and can be switched off with `--skip-inferred`.

1. **WebSocket and health paths.** The endpoint table lists `GET /health` and `GET /ws` next to a base
   path of `/api/v1`. The tools assume both live under `/api/v1` (`/api/v1/ws`). Override with `--ws-url`.
2. **Status while queued.** The contract never says what `status` a request has while
   `waiting_for_unit` is true, or when `dispatched` is stamped. The Flutter store keeps `requested`
   until a unit is assigned; the tools assume that.
3. **Meaning of `en_route` and `arrived`.** Not defined. The Flutter store sets `en_route` on pickup
   (patient on board) and `arrived` when the unit reaches the hospital; the tools assume that.
4. **Success status codes.** Only `POST /requests` says `201`. Everything else is assumed `200`.
5. **`400 bad_request` triggers are unspecified.** *Inferred* checks expect 400 for an unknown
   `condition`, a malformed JSON body, `dispatch` without `hospital_id`, a non-integer beds `delta`,
   and a `PUT /sim` speed other than 1, 5, 20.
6. **Dispatch to an unknown hospital** could be 400 or 404; the checker expects 404 (*inferred*).
   Whether dispatching to a hospital with no beds or the wrong specialty is allowed is also unspecified
   (the Flutter store allows it).
7. **Timestamp clock.** `created_at`, `timeline` and vitals `at` are "ISO-8601 UTC" but it is not said
   whether they are wall-clock or simulated time. `loadsim.py` therefore measures dispatch-to-handover
   in real seconds and converts with the sim speed instead of reading the timeline.
8. **Score rounding.** The example shows rounded numbers (`0.82`) while the test vectors demand `1e-6`
   for scores. The checker recomputes every score and accepts `1e-3`; a server that rounds to two
   decimals will fail it, which is a real inconsistency to settle.
9. **Vitals body.** "Vitals (without `at`)" does not say whether numeric fields may be omitted or must be
   explicit `null`, what ranges are valid (only the SQL `CHECK`s say 0-300, 0-300, 0-200, 0-100), or
   whether vitals are accepted on a `handed_over` request. The tools always send all five fields.
10. **ETA fields after pickup.** `eta_to_patient_s` and `eta_to_hospital_s` are only specified as
    "null until assigned / chosen". The tools only check type and `>= 0`.
11. **`HospitalMatch` distance and ETA** are assumed to be patient-to-hospital (not unit-to-hospital),
    which is what the scoring rules imply.
12. **Hospital `specialties` never contain `other`** (the SQL `CHECK` says so; the contract says `other` is
    supported everywhere). The `hospital` schema enforces that.
13. **WebSocket `sim` event** is assumed flat (`{"type":"sim","speed":20}`), and the snapshot's `sim` is
    `{"speed": n}`, matching the table.
14. **Re-dispatching a queued request** (hospital chosen, no unit yet) is assumed to be `409`, because
    "already dispatched" is judged by `hospital_id`, as in the Flutter store.
