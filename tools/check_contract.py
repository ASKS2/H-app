"""Conformance checker: does a running server behave as docs/API.md says?

Calls every endpoint, validates every response body against the JSON Schemas in
``tools/schemas/``, checks the 400/404/409 error cases, the scoring maths, and the
WebSocket events. Exits 0 when everything passes, 1 when any check fails, 2 when the
server cannot be reached. Suitable for CI against the real server.

WARNING: this tool WRITES to the server it is pointed at. It creates requests, dispatches
them (which reserves beds and ties up ambulances), changes bed counts and the sim speed
(restored at the end). Point it at a development server, not at one with data you care about.

    python check_contract.py --base-url http://localhost:8080
"""

from __future__ import annotations

import argparse
import asyncio
import json
import sys
import time
from dataclasses import dataclass, field
from typing import Any

import httpx

from nexus_common import (
    DEFAULT_BASE_URL,
    BEDS_FOR_FULL_SCORE,
    ETA_CUTOFF_MINUTES,
    WEIGHT_BEDS,
    WEIGHT_ETA,
    WEIGHT_SPECIALTY,
    Api,
    Reply,
    eta_seconds,
    haversine_m,
    load_validators,
    schema_errors,
    ws_url,
)

STATUS_ORDER = ["requested", "dispatched", "en_route", "arrived", "handed_over"]
SCORE_TOLERANCE = 1e-6  # the tolerance docs/API.md and the shared test vectors use for scores
LOOSE_SCORE_TOLERANCE = 1e-3  # --loose-scores: for a server that rounds the scores it returns


@dataclass
class Outcome:
    name: str
    status: str  # "pass" | "fail" | "skip"
    detail: str = ""
    inferred: bool = False


@dataclass
class Checker:
    validators: dict[str, Any]
    skip_inferred: bool = False
    verbose: bool = False
    outcomes: list[Outcome] = field(default_factory=list)

    def _record(self, o: Outcome) -> bool:
        self.outcomes.append(o)
        tag = {"pass": "PASS", "fail": "FAIL", "skip": "SKIP"}[o.status]
        if o.status != "pass" or self.verbose:
            suffix = " (inferred)" if o.inferred and o.status == "fail" else ""
            print(f"{tag} {o.name}{suffix}" + (f"  -- {o.detail}" if o.detail else ""))
        return o.status == "pass"

    def check(self, name: str, ok: bool, detail: str = "", *, inferred: bool = False) -> bool:
        if inferred and self.skip_inferred:
            return self._record(Outcome(name, "skip", "inferred check skipped", True))
        return self._record(Outcome(name, "pass" if ok else "fail", "" if ok else detail, inferred))

    def skip(self, name: str, why: str) -> None:
        self._record(Outcome(name, "skip", why))

    def schema(self, name: str, schema: str, instance: Any, *, inferred: bool = False) -> bool:
        errs = schema_errors(self.validators[schema], instance)
        return self.check(f"{name} matches {schema} schema", not errs, "; ".join(errs), inferred=inferred)

    def status(self, name: str, reply: Reply, expected: int, *, inferred: bool = False) -> bool:
        return self.check(f"{name} returns {expected}", reply.status == expected,
                          f"got HTTP {reply.status}: {_short(reply.body)}", inferred=inferred)

    def error(self, name: str, reply: Reply, status: int, code: str, *, inferred: bool = False) -> bool:
        ok = self.status(name, reply, status, inferred=inferred)
        if reply.status >= 400 or ok:
            body_ok = self.schema(name + " error body", "error", reply.body, inferred=inferred)
            if body_ok:
                self.check(f"{name} error code is {code}", reply.body["error"]["code"] == code,
                           f"got {reply.body['error']['code']}", inferred=inferred)
        return ok

    @property
    def failed(self) -> list[Outcome]:
        return [o for o in self.outcomes if o.status == "fail"]


def _short(body: Any, limit: int = 160) -> str:
    text = body if isinstance(body, str) else json.dumps(body)
    return text if len(text) <= limit else text[:limit] + "..."


# ----------------------------------------------------------------- WebSocket tap
@dataclass
class WsTap:
    url: str
    messages: list[tuple[float, Any]] = field(default_factory=list)
    problems: list[str] = field(default_factory=list)
    connected: asyncio.Event = field(default_factory=asyncio.Event)
    task: asyncio.Task | None = None

    async def _run(self) -> None:
        from websockets.asyncio.client import connect

        try:
            async with connect(self.url, open_timeout=10, max_size=None) as ws:
                self.connected.set()
                async for raw in ws:
                    if isinstance(raw, bytes):
                        self.problems.append("received a binary frame; the contract says text frames")
                        continue
                    try:
                        self.messages.append((time.monotonic(), json.loads(raw)))
                    except ValueError:
                        self.problems.append(f"received a non-JSON text frame: {raw[:80]!r}")
        except asyncio.CancelledError:
            raise
        except Exception as exc:  # noqa: BLE001 - reported as a failed check
            self.problems.append(f"websocket error: {type(exc).__name__}: {exc}")
        finally:
            self.connected.set()

    async def start(self) -> None:
        self.task = asyncio.create_task(self._run())
        await asyncio.wait_for(self.connected.wait(), timeout=15)

    async def stop(self) -> None:
        if self.task:
            self.task.cancel()
            try:
                await self.task
            except asyncio.CancelledError:
                pass

    async def wait_for_type(self, typ: str, timeout: float) -> bool:
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if any(isinstance(m, dict) and m.get("type") == typ for _, m in self.messages):
                return True
            await asyncio.sleep(0.05)
        return False


# ----------------------------------------------------------------- semantic checks
def check_matches(ck: Checker, label: str, matches: list[dict], hospitals: list[dict], req: dict,
                  score_tol: float = SCORE_TOLERANCE) -> None:
    by_id = {h["id"]: h for h in hospitals}
    ck.check(f"{label}: one match per hospital", sorted(m["hospital_id"] for m in matches) == sorted(by_id),
             f"got {[m['hospital_id'] for m in matches]}")
    bad: list[str] = []
    for m in matches:
        h = by_id.get(m["hospital_id"])
        if h is None:
            continue
        dist = haversine_m(req["lat"], req["lng"], h["lat"], h["lng"])
        eta = eta_seconds(dist)
        eta_score = min(1.0, max(0.0, 1 - (eta / 60) / ETA_CUTOFF_MINUTES))
        spec = 1.0 if req["condition"] == "other" or req["condition"] in h["specialties"] else 0.0
        beds = 0.0 if h["free_beds"] <= 0 else min(1.0, h["free_beds"] / BEDS_FOR_FULL_SCORE)
        score = WEIGHT_ETA * eta_score + WEIGHT_SPECIALTY * spec + WEIGHT_BEDS * beds
        expected = {"distance_km": dist / 1000, "eta_seconds": eta, "eta_score": eta_score,
                    "specialty_score": spec, "bed_score": beds, "score": score}
        for key, want in expected.items():
            tol = 0.001 if key == "distance_km" else 0.5 if key == "eta_seconds" else score_tol
            if abs(m[key] - want) > tol:
                bad.append(f"{h['id']}.{key}={m[key]:.4f} expected {want:.4f}")
        if m["suitable"] != (spec > 0 and h["free_beds"] > 0):
            bad.append(f"{h['id']}.suitable={m['suitable']}")
    ck.check(f"{label}: scores, distance and ETA follow the simulation rules", not bad, "; ".join(bad[:4]))
    ranks = [(not m["suitable"], -m["score"]) for m in matches]
    ck.check(f"{label}: ranked suitable first, then score descending",
             all(a <= b for a, b in zip(ranks, ranks[1:])), f"order={[m['hospital_id'] for m in matches]}")


def check_request_state(ck: Checker, label: str, r: dict, *, assigned: bool | None = None) -> None:
    """Cross-field rules the contract implies for a request."""
    ck.check(f"{label}: status is in timeline", r["status"] in r["timeline"], f"timeline={r['timeline']}")
    if r["waiting_for_unit"]:
        ck.check(f"{label}: queued request has no ambulance and is still 'requested'",
                 r["ambulance_id"] is None and r["status"] == "requested",
                 f"status={r['status']} ambulance={r['ambulance_id']}")
    if assigned is True:
        ck.check(f"{label}: assigned request is 'dispatched' with an ambulance and not waiting",
                 r["ambulance_id"] is not None and r["status"] == "dispatched" and not r["waiting_for_unit"],
                 f"status={r['status']} ambulance={r['ambulance_id']} waiting={r['waiting_for_unit']}")
    if assigned is False:
        ck.check(f"{label}: unassigned request waits for a unit",
                 r["ambulance_id"] is None and r["waiting_for_unit"] and r["status"] == "requested",
                 f"status={r['status']} ambulance={r['ambulance_id']} waiting={r['waiting_for_unit']}")


# ----------------------------------------------------------------------- the run
async def run_checks(args: argparse.Namespace) -> int:
    validators = load_validators()
    ck = Checker(validators, skip_inferred=args.skip_inferred, verbose=args.verbose)
    tap = WsTap(ws_url(args.base_url, args.ws_url))
    original_speed: int | None = None

    async with Api(args.base_url, timeout=args.http_timeout) as api:
        try:
            health = await api.get("/health")
        except httpx.HTTPError as exc:
            print(f"ERROR cannot reach {args.base_url}: {type(exc).__name__}: {exc}", file=sys.stderr)
            return 2

        # ---------------------------------------------------------------- reads
        ck.status("GET /health", health, 200)
        ck.schema("GET /health", "health", health.body)

        r = await api.get("/hospitals")
        ck.status("GET /hospitals", r, 200)
        if not (r.ok and isinstance(r.body, list)):
            ck.check("GET /hospitals returns an array", False, _short(r.body))
            return _finish(ck)
        hospitals = r.body
        for h in hospitals:
            if not ck.schema(f"hospital {h.get('id')}", "hospital", h):
                break
        ck.check("11 hospitals (the seed in docs/API.md)", len(hospitals) == 11, f"got {len(hospitals)}")
        ck.check("hospital ids are unique", len({h.get("id") for h in hospitals}) == len(hospitals))
        ck.check("free_beds never exceeds capacity",
                 all(h["free_beds"] <= h["capacity"] for h in hospitals if isinstance(h, dict)
                     and isinstance(h.get("free_beds"), int) and isinstance(h.get("capacity"), int)))

        r = await api.get("/ambulances")
        ck.status("GET /ambulances", r, 200)
        if r.ok and isinstance(r.body, list):
            bad = [a for a in r.body if schema_errors(validators["ambulance"], a)]
            ck.check("every ambulance matches ambulance schema", not bad,
                     "; ".join(schema_errors(validators["ambulance"], bad[0])) if bad else "")
            ck.check("15 ambulances (the fleet in docs/API.md)", len(r.body) == 15, f"got {len(r.body)}")
            ck.check("ambulance ids are unique", len({a.get("id") for a in r.body}) == len(r.body))
        else:
            ck.check("GET /ambulances returns an array", False, _short(r.body))

        r = await api.get("/requests")
        ck.status("GET /requests", r, 200)
        ck.check("GET /requests returns an array", isinstance(r.body, list), _short(r.body))

        r = await api.get("/sim")
        ck.status("GET /sim", r, 200)
        ck.schema("GET /sim", "sim", r.body)
        original_speed = r.body.get("speed") if isinstance(r.body, dict) else None

        # ------------------------------------------------------------- WebSocket
        try:
            await tap.start()
        except Exception as exc:  # noqa: BLE001
            tap.problems.append(f"could not start websocket: {exc}")
        await tap.wait_for_type("snapshot", timeout=5)
        ck.check("WebSocket /ws connects", not tap.problems and bool(tap.messages),
                 "; ".join(tap.problems) or "no snapshot received within 5 s")
        if tap.messages:
            first = tap.messages[0][1]
            ck.check("WebSocket sends a snapshot first",
                     isinstance(first, dict) and first.get("type") == "snapshot", _short(first))

        try:
            await _mutating_checks(ck, api, tap, hospitals, args)
        finally:
            # Always put the sim speed back, even if a check blew up.
            if original_speed in (1, 5, 20):
                await api.call("PUT", "/sim", json_body={"speed": original_speed})
            await asyncio.sleep(0.3)  # let trailing events arrive
            await tap.stop()

    _check_ws_messages(ck, tap, validators)
    return _finish(ck)


async def _mutating_checks(ck: Checker, api: Api, tap: WsTap, hospitals: list[dict], args: argparse.Namespace) -> None:
    # ------------------------------------------------------------------- sim
    r = await api.call("PUT", "/sim", json_body={"speed": 20})
    ck.status("PUT /sim speed 20", r, 200)
    ck.schema("PUT /sim", "sim", r.body)
    ck.check("PUT /sim echoes the new speed", isinstance(r.body, dict) and r.body.get("speed") == 20, _short(r.body))
    g = await api.get("/sim")
    ck.check("GET /sim reflects PUT /sim", isinstance(g.body, dict) and g.body.get("speed") == 20, _short(g.body))
    r = await api.call("PUT", "/sim", json_body={"speed": 7})
    ck.error("PUT /sim with speed 7 (allowed: 1, 5, 20)", r, 400, "bad_request", inferred=True)
    # Slow the world down so bed drift cannot race the bed assertions below.
    r = await api.call("PUT", "/sim", json_body={"speed": 1})
    ck.check("PUT /sim speed 1", r.status == 200, _short(r.body))

    # ------------------------------------------------------------- 404 cases
    ghost = "NX-999999"
    for method, path, body in [
        ("GET", f"/requests/{ghost}", None),
        ("GET", f"/requests/{ghost}/matches", None),
        ("POST", f"/requests/{ghost}/dispatch", {"hospital_id": hospitals[0]["id"]}),
        ("POST", f"/requests/{ghost}/pickup", None),
        ("POST", f"/requests/{ghost}/vitals", {"heart_rate": 80, "systolic": 120, "diastolic": 80, "spo2": 98, "note": ""}),
        ("POST", f"/requests/{ghost}/handover", None),
        ("PATCH", "/hospitals/no-such-hospital/beds", {"delta": 1}),
    ]:
        r = await api.call(method, path, json_body=body)
        ck.error(f"{method} {path.replace(ghost, '{unknown id}')}", r, 404, "not_found")

    # --------------------------------------------------------------- creating
    r1 = await api.post("/requests", {"patient_name": "  ", "condition": "cardiac", "severity": "critical",
                                      "notes": "conformance check A", "lat": 28.6315, "lng": 77.2167})
    ck.status("POST /requests (blank name, no age)", r1, 201)
    if not ck.schema("POST /requests", "request", r1.body):
        return
    req1 = r1.body
    ck.check("new request id looks like NX-<counter>=1001+", req1["id"].startswith("NX-") and int(req1["id"][3:]) >= 1001, req1["id"])
    ck.check("blank patient_name becomes 'Unknown patient'", req1["patient_name"] == "Unknown patient", req1["patient_name"])
    ck.check("new request is 'requested' with no hospital, ambulance or ETA",
             req1["status"] == "requested" and req1["hospital_id"] is None and req1["ambulance_id"] is None
             and req1["eta_to_patient_s"] is None and req1["eta_to_hospital_s"] is None
             and not req1["waiting_for_unit"] and req1["vitals"] == [], _short(req1))
    ck.check("age is null when omitted", req1["age"] is None, str(req1["age"]))

    r2 = await api.post("/requests", {"patient_name": "Asha", "age": 52, "condition": "trauma", "severity": "serious",
                                      "notes": "conformance check B", "lat": 28.55, "lng": 77.25})
    ck.status("POST /requests (with age)", r2, 201)
    if not ck.schema("POST /requests (with age)", "request", r2.body):
        return
    req2 = r2.body
    ck.check("request keeps patient_name and age", req2["patient_name"] == "Asha" and req2["age"] == 52, _short(req2))
    ck.check("request ids increase", int(req2["id"][3:]) > int(req1["id"][3:]), f"{req1['id']} then {req2['id']}")

    lst = await api.get("/requests")
    if lst.ok and isinstance(lst.body, list):
        ids = [x.get("id") for x in lst.body]
        ck.check("GET /requests lists newest first", req1["id"] in ids and req2["id"] in ids and ids.index(req2["id"]) < ids.index(req1["id"]), f"first ids: {ids[:4]}")
        bad = [x for x in lst.body if schema_errors(ck.validators["request"], x)]
        ck.check("every listed request matches request schema", not bad,
                 "; ".join(schema_errors(ck.validators["request"], bad[0])) if bad else "")
    one = await api.get(f"/requests/{req1['id']}")
    ck.status("GET /requests/{id}", one, 200)
    ck.schema("GET /requests/{id}", "request", one.body)

    # ---------------------------------------------------------------- 400 cases
    r = await api.post("/requests", {"patient_name": "X", "condition": "alien", "severity": "critical", "notes": "",
                                     "lat": 28.6, "lng": 77.2})
    ck.error("POST /requests with an unknown condition", r, 400, "bad_request", inferred=True)
    r = await api.call("POST", "/requests", raw_body=b"{this is not json")
    ck.error("POST /requests with a malformed JSON body", r, 400, "bad_request", inferred=True)
    r = await api.call("POST", f"/requests/{req2['id']}/dispatch", json_body={})
    ck.error("POST dispatch without hospital_id", r, 400, "bad_request", inferred=True)
    r = await api.call("POST", f"/requests/{req2['id']}/dispatch", json_body={"hospital_id": "no-such-hospital"})
    ck.error("POST dispatch to an unknown hospital", r, 404, "not_found", inferred=True)
    r = await api.call("PATCH", f"/hospitals/{hospitals[0]['id']}/beds", json_body={"delta": "lots"})
    ck.error("PATCH beds with a non-integer delta", r, 400, "bad_request", inferred=True)

    # ------------------------------------------------------------ 409 before dispatch
    r = await api.post(f"/requests/{req2['id']}/pickup")
    ck.error("POST pickup on an undispatched request", r, 409, "conflict")
    r = await api.post(f"/requests/{req2['id']}/handover")
    ck.error("POST handover on an undispatched request", r, 409, "conflict")

    # ---------------------------------------------------------------- matches
    fresh = await api.get("/hospitals")
    live_hospitals = fresh.body if fresh.ok else hospitals
    m = await api.get(f"/requests/{req1['id']}/matches")
    ck.status("GET /requests/{id}/matches", m, 200)
    if not (m.ok and isinstance(m.body, list)):
        return
    bad = [x for x in m.body if schema_errors(ck.validators["hospital_match"], x)]
    ck.check("every match matches hospital_match schema", not bad,
             "; ".join(schema_errors(ck.validators["hospital_match"], bad[0])) if bad else "")
    if bad:
        return
    score_tol = LOOSE_SCORE_TOLERANCE if args.loose_scores else SCORE_TOLERANCE
    check_matches(ck, "matches (cardiac)", m.body, live_hospitals, req1, score_tol)
    m2 = await api.get(f"/requests/{req2['id']}/matches")
    if m2.ok and isinstance(m2.body, list) and not any(schema_errors(ck.validators["hospital_match"], x) for x in m2.body):
        check_matches(ck, "matches (trauma)", m2.body, live_hospitals, req2, score_tol)

    # --------------------------------------------------------------- dispatch
    top = next((x for x in m.body if x["suitable"]), None)
    if top is None:
        ck.skip("dispatch", "no suitable hospital for the cardiac request")
        return
    before = next(h for h in live_hospitals if h["id"] == top["hospital_id"])["free_beds"]
    d = await api.post(f"/requests/{req1['id']}/dispatch", {"hospital_id": top["hospital_id"]})
    ck.status("POST /requests/{id}/dispatch", d, 200)
    if ck.schema("POST dispatch", "request", d.body):
        dreq = d.body
        ck.check("dispatch sets hospital_id", dreq["hospital_id"] == top["hospital_id"], str(dreq["hospital_id"]))
        check_request_state(ck, "after dispatch", dreq, assigned=dreq["ambulance_id"] is not None)
        ck.check("dispatch timeline has 'dispatched' exactly when a unit is assigned",
                 ("dispatched" in dreq["timeline"]) == (dreq["ambulance_id"] is not None), str(dreq["timeline"]))
        h_after = next((h for h in (await api.get("/hospitals")).body if h["id"] == top["hospital_id"]), {})
        ck.check("dispatch reserves one bed", h_after.get("free_beds") == before - 1,
                 f"free_beds {before} -> {h_after.get('free_beds')}")
        if dreq["ambulance_id"]:
            ambs = (await api.get("/ambulances")).body
            amb = next((a for a in ambs if a["id"] == dreq["ambulance_id"]), None)
            ck.check("assigned ambulance is tied to the request",
                     amb is not None and amb["request_id"] == req1["id"] and amb["state"] in ("to_scene", "at_scene"),
                     _short(amb))
            ck.check("assigned request has an ETA to the patient", dreq["eta_to_patient_s"] is not None)
        ck.check("dispatched request has an ETA to the hospital", dreq["eta_to_hospital_s"] is not None)
    r = await api.post(f"/requests/{req1['id']}/dispatch", {"hospital_id": top["hospital_id"]})
    ck.error("POST dispatch twice", r, 409, "conflict")
    got = await api.get(f"/requests/{req1['id']}")
    ck.check("GET /requests/{id} shows the dispatch", got.ok and got.body.get("hospital_id") == top["hospital_id"], _short(got.body))

    # ----------------------------------------------------------------- vitals
    v = await api.post(f"/requests/{req1['id']}/vitals", {"heart_rate": 112, "systolic": 90, "diastolic": 60,
                                                        "spo2": 94, "note": "Sweating"})
    ck.status("POST /requests/{id}/vitals", v, 200)
    if ck.schema("POST vitals", "request", v.body):
        vit = v.body["vitals"]
        ck.check("vitals are appended with a timestamp", len(vit) == 1 and vit[0]["heart_rate"] == 112 and vit[0]["spo2"] == 94
                 and vit[0]["note"] == "Sweating", _short(vit))
    v = await api.post(f"/requests/{req1['id']}/vitals", {"heart_rate": None, "systolic": None, "diastolic": None,
                                                        "spo2": None, "note": "no readings"})
    ck.status("POST vitals with null numbers", v, 200)
    if ck.schema("POST vitals (nulls)", "request", v.body):
        ck.check("second vitals entry is appended after the first", len(v.body["vitals"]) == 2
                 and v.body["vitals"][1]["heart_rate"] is None, _short(v.body["vitals"]))

    # ------------------------------------------------------- 409 after dispatch
    ambs = (await api.get("/ambulances")).body
    unit = next((a for a in ambs if a["request_id"] == req1["id"]), None)
    if unit is not None and unit["state"] == "to_scene":
        r = await api.post(f"/requests/{req1['id']}/pickup")
        ck.error("POST pickup while the unit is still to_scene", r, 409, "conflict")
    elif unit is None:
        r = await api.post(f"/requests/{req1['id']}/pickup")
        ck.error("POST pickup on a queued request (no unit)", r, 409, "conflict")
    else:
        ck.skip("pickup 409 before arrival", f"unit already {unit['state']}")
    r = await api.post(f"/requests/{req1['id']}/handover")
    ck.error("POST handover before arrival", r, 409, "conflict")

    # ------------------------------------------------------------------- beds
    target = live_hospitals[-1]
    cur = (await api.get("/hospitals")).body
    start = next(h for h in cur if h["id"] == target["id"])
    r = await api.call("PATCH", f"/hospitals/{target['id']}/beds", json_body={"delta": -1})
    ck.status("PATCH /hospitals/{id}/beds -1", r, 200)
    if ck.schema("PATCH beds", "hospital", r.body):
        want = max(0, start["free_beds"] - 1)
        ck.check("PATCH beds -1 removes one free bed", r.body["free_beds"] == want, f"{start['free_beds']} -> {r.body['free_beds']}")
    r = await api.call("PATCH", f"/hospitals/{target['id']}/beds", json_body={"delta": 10_000})
    ck.check("PATCH beds clamps at capacity", r.ok and r.body.get("free_beds") == start["capacity"], _short(r.body))
    r = await api.call("PATCH", f"/hospitals/{target['id']}/beds", json_body={"delta": -10_000})
    ck.check("PATCH beds clamps at 0", r.ok and r.body.get("free_beds") == 0, _short(r.body))
    r = await api.call("PATCH", f"/hospitals/{target['id']}/beds", json_body={"delta": start["free_beds"]})
    ck.check("PATCH beds restored to the original count", r.ok and r.body.get("free_beds") == start["free_beds"], _short(r.body))

    # ------------------------------------------------------------ the lifecycle
    if args.no_lifecycle:
        ck.skip("pickup/handover lifecycle", "--no-lifecycle given")
    else:
        await _lifecycle(ck, api, args)

    # --------------------------------------------------------------- ws events
    got_amb = await tap.wait_for_type("ambulances", timeout=5)
    ck.check("WebSocket sent an 'ambulances' event", got_amb, "none seen within 5 s")


async def _lifecycle(ck: Checker, api: Api, args: argparse.Namespace) -> None:
    """Drive one request all the way: dispatch, wait at_scene, pickup, arrive, handover."""
    poll = args.poll_interval
    deadline = time.monotonic() + args.lifecycle_timeout
    await api.call("PUT", "/sim", json_body={"speed": 5})
    ambs = (await api.get("/ambulances")).body
    free = next((a for a in ambs if a["state"] == "available"), None)
    if free is None:
        ck.skip("pickup/handover lifecycle", "no available ambulance to place the patient next to")
        return
    created = await api.post("/requests", {"patient_name": "Lifecycle", "age": 40, "condition": "other",
                                           "severity": "serious", "notes": "conformance lifecycle",
                                           "lat": free["lat"], "lng": free["lng"]})
    if created.status != 201 or not isinstance(created.body, dict) or "id" not in created.body:
        ck.check("lifecycle: POST /requests", False, f"got HTTP {created.status}: {_short(created.body)}")
        return
    rid = created.body["id"]
    matches = (await api.get(f"/requests/{rid}/matches")).body
    if not isinstance(matches, list):
        ck.check("lifecycle: GET matches returns an array", False, _short(matches))
        return
    top = next((x for x in matches if isinstance(x, dict) and x.get("suitable")), None)
    if top is None:
        ck.skip("pickup/handover lifecycle", "no suitable hospital")
        return
    d = await api.post(f"/requests/{rid}/dispatch", {"hospital_id": top["hospital_id"]})
    if not d.ok or d.body.get("ambulance_id") is None:
        ck.skip("pickup/handover lifecycle", "request was queued (no free ambulance); cannot follow a unit")
        return
    unit_id = d.body["ambulance_id"]
    seen = [d.body["status"]]

    async def unit_state() -> str | None:
        a = next((x for x in (await api.get("/ambulances")).body if x["id"] == unit_id), None)
        return a["state"] if a else None

    async def wait_for(pred, what: str) -> Any:
        sped_up = False
        t0 = time.monotonic()
        while time.monotonic() < deadline:
            cur = await api.get(f"/requests/{rid}")
            if cur.ok and cur.body["status"] != seen[-1]:
                seen.append(cur.body["status"])
            result = await pred(cur.body if cur.ok else None)
            if result:
                return result
            if not sped_up and time.monotonic() - t0 > 8:
                await api.call("PUT", "/sim", json_body={"speed": 20})
                sped_up = True
            await asyncio.sleep(poll)
        ck.check(f"lifecycle: {what} within {args.lifecycle_timeout:.0f} s", False, f"timed out; statuses seen {seen}")
        return None

    async def at_scene_or_gone(body: Any) -> str | None:
        st = await unit_state()
        return st if st in ("at_scene", "to_hospital", "at_hospital") else None

    st = await wait_for(at_scene_or_gone, "unit reaches the scene")
    if st is None:
        return
    p = await api.post(f"/requests/{rid}/pickup")
    if st == "at_scene" and p.status == 200:
        ck.status("POST pickup while at_scene", p, 200)
        if ck.schema("POST pickup", "request", p.body):
            ck.check("pickup moves the request to en_route", p.body["status"] == "en_route" and "en_route" in p.body["timeline"], _short(p.body))
        ck.check("pickup sends the unit to the hospital", await unit_state() == "to_hospital", str(await unit_state()))
    elif p.status == 409 and st != "at_scene":
        ck.skip("POST pickup while at_scene", f"unit left the scene by itself (auto pickup after 15 sim s) before we could confirm; unit was {st}")
    else:
        ck.status("POST pickup while at_scene", p, 200)
    await api.call("PUT", "/sim", json_body={"speed": 20})

    async def arrived(body: Any) -> Any:
        return body if body and body["status"] == "arrived" else None

    arr = await wait_for(arrived, "request arrives at the hospital")
    if arr is None:
        return
    ck.schema("arrived request", "request", arr)
    ck.check("arrived: timeline has 'arrived' and the unit is at_hospital", "arrived" in arr["timeline"] and await unit_state() == "at_hospital",
             f"unit={await unit_state()}")
    h = await api.post(f"/requests/{rid}/handover")
    ck.status("POST handover when arrived", h, 200)
    if ck.schema("POST handover", "request", h.body):
        ck.check("handover sets status handed_over", h.body["status"] == "handed_over" and "handed_over" in h.body["timeline"], _short(h.body))
    unit_after = next((x for x in (await api.get("/ambulances")).body if x["id"] == unit_id), None)
    ck.check("handover frees the ambulance", unit_after is not None and unit_after["state"] == "available" and unit_after["request_id"] is None, _short(unit_after))
    ck.check("statuses only ever moved forward", [STATUS_ORDER.index(s) for s in seen] == sorted(STATUS_ORDER.index(s) for s in seen), str(seen))
    r = await api.post(f"/requests/{rid}/handover")
    ck.error("POST handover twice", r, 409, "conflict")
    await _stale_commands(ck, api, rid, unit_after, args)


async def _stale_commands(ck: Checker, api: Api, rid: str, freed_unit: dict | None, args: argparse.Namespace) -> None:
    """Commands sent to a request that is already handed over must not change anything.

    A phone with an old screen can send these. The interesting case is a pickup after the
    freed ambulance has been given to a new patient: the old request must not move.
    """
    r = await api.post(f"/requests/{rid}/pickup")
    ck.error("POST pickup on a handed-over request", r, 409, "conflict", inferred=True)
    r = await api.post(f"/requests/{rid}/dispatch", {"hospital_id": "aiims"})
    ck.error("POST dispatch on a handed-over request", r, 409, "conflict", inferred=True)
    if freed_unit is None:
        return

    # Give the freed unit to a new patient standing right next to it, and wait until it is there.
    created = await api.post("/requests", {"patient_name": "Stale pickup", "age": 30, "condition": "other",
                                           "severity": "serious", "notes": "conformance stale pickup",
                                           "lat": freed_unit["lat"], "lng": freed_unit["lng"]})
    if created.status != 201 or not isinstance(created.body, dict) or "id" not in created.body:
        ck.skip("stale pickup after the ambulance moved on", "could not create the second request")
        return
    new_id = created.body["id"]
    matches = (await api.get(f"/requests/{new_id}/matches")).body
    top = next((x for x in matches if isinstance(x, dict) and x.get("suitable")), None) if isinstance(matches, list) else None
    if top is None:
        ck.skip("stale pickup after the ambulance moved on", "no suitable hospital for the second request")
        return
    d = await api.post(f"/requests/{new_id}/dispatch", {"hospital_id": top["hospital_id"]})
    if not d.ok or not isinstance(d.body, dict) or d.body.get("ambulance_id") != freed_unit["id"]:
        ck.skip("stale pickup after the ambulance moved on", "the freed unit was not the one assigned to the second request")
        return
    deadline = time.monotonic() + 30
    state = None
    while time.monotonic() < deadline:
        ambs = (await api.get("/ambulances")).body
        unit = next((a for a in ambs if a["id"] == freed_unit["id"]), None) if isinstance(ambs, list) else None
        state = unit["state"] if unit else None
        if state == "at_scene":
            break
        await asyncio.sleep(args.poll_interval)
    if state != "at_scene":
        ck.skip("stale pickup after the ambulance moved on", f"the unit was {state}, not at_scene, when we looked")
    else:
        r = await api.post(f"/requests/{rid}/pickup")
        ck.error("POST pickup on a handed-over request while its old ambulance is at another patient",
                 r, 409, "conflict", inferred=True)
        old = await api.get(f"/requests/{rid}")
        ck.check("the handed-over request stays handed_over", old.ok and old.body.get("status") == "handed_over",
                 _short(old.body))
        new = await api.get(f"/requests/{new_id}")
        ck.check("the second request is not moved on by the stale pickup",
                 new.ok and new.body.get("status") == "dispatched", _short(new.body))

    # Leave the server tidy: finish the second request.
    deadline = time.monotonic() + args.lifecycle_timeout
    picked = False
    while time.monotonic() < deadline:
        cur = await api.get(f"/requests/{new_id}")
        if not cur.ok:
            return
        if cur.body["status"] == "arrived":
            await api.post(f"/requests/{new_id}/handover")
            return
        if cur.body["status"] == "dispatched" and not picked:
            p = await api.post(f"/requests/{new_id}/pickup")
            picked = p.ok
        await asyncio.sleep(args.poll_interval)


def _check_ws_messages(ck: Checker, tap: WsTap, validators: dict[str, Any]) -> None:
    ck.check("WebSocket frames were all JSON text", not tap.problems, "; ".join(tap.problems))
    seen: dict[str, int] = {}
    bad: list[str] = []
    for _, msg in tap.messages:
        typ = msg.get("type") if isinstance(msg, dict) else None
        schema = f"ws_{typ}"
        if typ not in ("snapshot", "ambulances", "request", "hospital", "sim"):
            bad.append(f"unknown event type {typ!r}")
            continue
        seen[typ] = seen.get(typ, 0) + 1
        errs = schema_errors(validators[schema], msg, limit=2)
        if errs and len(bad) < 5:
            bad.append(f"{typ}: {'; '.join(errs)}")
    ck.check(f"all {len(tap.messages)} WebSocket events match their schemas", not bad, " | ".join(bad))
    for typ in ("snapshot", "request", "hospital", "sim"):
        ck.check(f"WebSocket sent a '{typ}' event", typ in seen, f"event counts: {seen}")
    ck.check("WebSocket sent exactly one snapshot", seen.get("snapshot", 0) == 1, f"got {seen.get('snapshot', 0)}")


def _finish(ck: Checker) -> int:
    passed = sum(o.status == "pass" for o in ck.outcomes)
    failed = len(ck.failed)
    skipped = sum(o.status == "skip" for o in ck.outcomes)
    print(f"\n{passed} passed, {failed} failed, {skipped} skipped ({len(ck.outcomes)} checks)")
    if failed:
        inferred = sum(o.inferred for o in ck.failed)
        if inferred:
            print(f"{inferred} of the failures are 'inferred' checks (behaviour the contract only implies); "
                  "see tools/README.md. Use --skip-inferred to leave them out.")
        return 1
    print("OK: the server conforms to docs/API.md as far as these checks go")
    return 0


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="Check a running Nexus server against docs/API.md. "
                                            "Writes test data to the server; use a dev instance.")
    p.add_argument("--base-url", default=DEFAULT_BASE_URL)
    p.add_argument("--ws-url", default=None, help="full WebSocket URL if it is not <base>/api/v1/ws")
    p.add_argument("--no-lifecycle", action="store_true",
                   help="skip the slow pickup -> arrived -> handover walk-through")
    p.add_argument("--lifecycle-timeout", type=float, default=300.0, help="real seconds allowed for the lifecycle")
    p.add_argument("--poll-interval", type=float, default=0.1, help="seconds between polls during the lifecycle")
    p.add_argument("--skip-inferred", action="store_true", help="skip checks the contract only implies (see README)")
    p.add_argument("--loose-scores", action="store_true",
                   help="accept scores within 1e-3 instead of the contract's 1e-6 (for servers that round)")
    p.add_argument("--http-timeout", type=float, default=30.0)
    p.add_argument("-v", "--verbose", action="store_true", help="print passing checks too")
    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    return asyncio.run(run_checks(args))


if __name__ == "__main__":
    raise SystemExit(main())
