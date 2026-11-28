"""Load simulator: fires fake emergencies at a Nexus server and reports how it coped.

For each emergency it picks a random point in the Delhi demo area and a random condition
and severity, then plays the whole story the way the apps would:

  POST /requests -> GET /matches -> POST /dispatch to the top suitable hospital
  -> (optionally) POST /vitals -> wait for the unit to be ``at_scene`` -> POST /pickup
  -> wait for status ``arrived`` -> POST /handover

It also subscribes to ``/ws`` and counts events per type. At the end it prints a summary:
requests completed, how many had to queue for a unit, API latency p50/p95/max, and the
time from dispatch to handover in simulated seconds.

WARNING: this writes a lot of data to the server. Use a development instance.

    python loadsim.py --base-url http://localhost:8080 --count 20 --rate 2 --speed 20
"""

from __future__ import annotations

import argparse
import asyncio
import json
import random
import sys
import time
from collections import Counter
from dataclasses import dataclass, field
from typing import Any

import httpx

from nexus_common import (
    CONDITIONS,
    DEFAULT_BASE_URL,
    SEVERITIES,
    SIM_SPEEDS,
    Api,
    percentile,
    random_patient_point,
    ws_url,
)

FIRST_NAMES = ["Asha", "Ravi", "Meera", "Imran", "Priya", "Arjun", "Sunita", "Karan", "Fatima", "Vikram"]


@dataclass
class Emergency:
    index: int
    outcome: str = "pending"  # completed | no_suitable_hospital | timed_out | error
    request_id: str | None = None
    condition: str = ""
    severity: str = ""
    queued: bool = False  # ever seen with waiting_for_unit = true
    pickup_conflict: bool = False  # our /pickup lost the race with the server's auto pickup
    vitals_posted: bool = False
    dispatch_at: float | None = None  # perf_counter at dispatch response
    handover_at: float | None = None
    error: str = ""

    @property
    def dispatch_to_handover_s(self) -> float | None:
        if self.dispatch_at is None or self.handover_at is None:
            return None
        return self.handover_at - self.dispatch_at


@dataclass
class WsCounter:
    url: str
    counts: Counter = field(default_factory=Counter)
    error: str = ""
    connected: asyncio.Event = field(default_factory=asyncio.Event)
    task: asyncio.Task | None = None

    async def _run(self) -> None:
        from websockets.asyncio.client import connect

        try:
            async with connect(self.url, open_timeout=10, max_size=None) as ws:
                self.connected.set()
                async for raw in ws:
                    try:
                        typ = json.loads(raw).get("type", "?")
                    except (ValueError, AttributeError):
                        typ = "<invalid>"
                    self.counts[typ] += 1
        except asyncio.CancelledError:
            raise
        except Exception as exc:  # noqa: BLE001 - reported in the summary
            self.error = f"{type(exc).__name__}: {exc}"
        finally:
            self.connected.set()

    async def start(self) -> None:
        self.task = asyncio.create_task(self._run())
        try:
            await asyncio.wait_for(self.connected.wait(), timeout=15)
        except asyncio.TimeoutError:
            self.error = "timed out connecting"

    async def stop(self) -> None:
        if self.task:
            self.task.cancel()
            try:
                await self.task
            except asyncio.CancelledError:
                pass


async def run_emergency(api: Api, em: Emergency, rng: random.Random, args: argparse.Namespace) -> None:
    deadline = time.monotonic() + args.timeout
    try:
        lat, lng = random_patient_point(rng)
        em.condition, em.severity = rng.choice(CONDITIONS), rng.choice(SEVERITIES)
        created = await api.post("/requests", {
            "patient_name": rng.choice(FIRST_NAMES), "age": rng.choice([None, rng.randint(1, 95)]),
            "condition": em.condition, "severity": em.severity, "notes": f"loadsim #{em.index}",
            "lat": round(lat, 5), "lng": round(lng, 5)})
        if created.status != 201 or not isinstance(created.body, dict) or "id" not in created.body:
            return _fail(em, f"POST /requests -> {created.status} {created.body}")
        em.request_id = rid = created.body["id"]

        matches = await api.get(f"/requests/{rid}/matches")
        if not matches.ok:
            return _fail(em, f"GET matches -> {matches.status} {matches.body}")
        if not isinstance(matches.body, list):
            return _fail(em, f"GET matches -> unexpected body {matches.body}")
        top = next((m for m in matches.body if m.get("suitable")), None)
        if top is None:
            em.outcome = "no_suitable_hospital"
            return

        dispatched = await api.post(f"/requests/{rid}/dispatch", {"hospital_id": top["hospital_id"]})
        if not dispatched.ok:
            return _fail(em, f"POST dispatch -> {dispatched.status} {dispatched.body}")
        em.dispatch_at = time.perf_counter()
        em.queued = bool(dispatched.body.get("waiting_for_unit"))

        if rng.random() < args.vitals_prob:
            v = await api.post(f"/requests/{rid}/vitals", {
                "heart_rate": rng.randint(55, 150), "systolic": rng.randint(80, 180),
                "diastolic": rng.randint(50, 110), "spo2": rng.randint(85, 100), "note": "loadsim vitals"})
            if not v.ok:
                return _fail(em, f"POST vitals -> {v.status} {v.body}")
            em.vitals_posted = True

        picked_up = False
        while time.monotonic() < deadline:
            cur = await api.get(f"/requests/{rid}")
            if not cur.ok:
                return _fail(em, f"GET request -> {cur.status} {cur.body}")
            body = cur.body
            em.queued = em.queued or bool(body.get("waiting_for_unit"))
            if body["status"] == "arrived":
                done = await api.post(f"/requests/{rid}/handover")
                if not done.ok:
                    return _fail(em, f"POST handover -> {done.status} {done.body}")
                em.handover_at = time.perf_counter()
                em.outcome = "completed"
                return
            if body["status"] == "dispatched" and body.get("ambulance_id") and not picked_up:
                ambs = await api.get("/ambulances")
                unit = next((a for a in ambs.body if a["id"] == body["ambulance_id"]), None) if ambs.ok else None
                if unit and unit["state"] == "at_scene":
                    picked_up = True
                    p = await api.post(f"/requests/{rid}/pickup")
                    if p.status == 409:
                        em.pickup_conflict = True  # the server's auto pickup got there first
                    elif not p.ok:
                        return _fail(em, f"POST pickup -> {p.status} {p.body}")
            await asyncio.sleep(args.poll_interval)
        em.outcome = "timed_out"
    except Exception as exc:  # noqa: BLE001 - one bad response must not abort the whole run
        _fail(em, f"{type(exc).__name__}: {exc}")


def _fail(em: Emergency, why: str) -> None:
    em.outcome, em.error = "error", why


async def run(args: argparse.Namespace) -> tuple[int, dict[str, Any]]:
    rng = random.Random(args.seed)
    ws = WsCounter(ws_url(args.base_url, args.ws_url))
    emergencies = [Emergency(i + 1) for i in range(args.count)]
    async with Api(args.base_url, timeout=args.http_timeout) as api:
        try:
            health = await api.get("/health")
        except httpx.HTTPError as exc:
            print(f"ERROR cannot reach {args.base_url}: {type(exc).__name__}: {exc}", file=sys.stderr)
            return 2, {}
        if not health.ok:
            print(f"ERROR GET /health -> {health.status}", file=sys.stderr)
            return 2, {}
        if args.speed is not None:
            r = await api.call("PUT", "/sim", json_body={"speed": args.speed})
            if not r.ok:
                print(f"ERROR could not set speed {args.speed}: {r.status} {r.body}", file=sys.stderr)
                return 2, {}
        sim = await api.get("/sim")
        speed = sim.body.get("speed", 5) if isinstance(sim.body, dict) else 5
        print(f"loadsim: {args.count} emergencies at {args.rate}/s against {args.base_url} (sim speed {speed}x)")

        await ws.start()
        started = time.perf_counter()
        tasks = []
        for i, em in enumerate(emergencies):
            # Pace launches against a fixed schedule so slow responses do not skew the rate.
            delay = started + i / args.rate - time.perf_counter()
            if delay > 0:
                await asyncio.sleep(delay)
            tasks.append(asyncio.create_task(run_emergency(api, em, random.Random(rng.random()), args)))
        await asyncio.gather(*tasks)
        wall = time.perf_counter() - started
        # The simulated-time figures use the speed read above, so notice if someone changed it.
        end_sim = await api.get("/sim")
        speed_end = end_sim.body.get("speed") if isinstance(end_sim.body, dict) else None
        await asyncio.sleep(0.2)  # let the last WebSocket events arrive
        await ws.stop()
        samples = list(api.samples)

    summary = summarise(emergencies, samples, ws, speed, wall)
    summary["sim_speed_changed"] = speed_end is not None and speed_end != speed
    print_summary(summary)
    if args.json_out:
        with open(args.json_out, "w", encoding="utf-8") as fh:
            json.dump(summary, fh, indent=2)
        print(f"\nwrote {args.json_out}")
    bad = summary["outcomes"].get("error", 0) + summary["outcomes"].get("timed_out", 0)
    return (1 if bad else 0), summary


def _stats(values: list[float]) -> dict[str, float]:
    return {"n": len(values), "p50": percentile(values, 50), "p95": percentile(values, 95), "max": max(values, default=0.0)}


def summarise(ems: list[Emergency], samples: list[tuple[str, float]], ws: WsCounter, speed: int, wall: float) -> dict[str, Any]:
    outcomes = Counter(e.outcome for e in ems)
    by_endpoint: dict[str, list[float]] = {}
    for label, secs in samples:
        by_endpoint.setdefault(label, []).append(secs * 1000)
    latencies = [s * 1000 for _, s in samples]
    trips = [e.dispatch_to_handover_s for e in ems if e.dispatch_to_handover_s is not None]
    return {
        "requested": len(ems),
        "wall_seconds": wall,
        "sim_speed": speed,
        "outcomes": dict(outcomes),
        "completed": outcomes["completed"],
        "queued": sum(e.queued for e in ems),
        "queued_completed": sum(e.queued and e.outcome == "completed" for e in ems),
        "vitals_posted": sum(e.vitals_posted for e in ems),
        "pickup_conflicts": sum(e.pickup_conflict for e in ems),
        "api_requests": len(samples),
        "latency_ms": _stats(latencies),
        "latency_ms_by_endpoint": {k: _stats(v) for k, v in sorted(by_endpoint.items())},
        "dispatch_to_handover_wall_s": _stats(trips),
        # 250 ms of real time advances 0.25 * speed sim seconds, so sim seconds = real seconds * speed.
        "dispatch_to_handover_sim_s": _stats([t * speed for t in trips]),
        "ws_events": dict(ws.counts),
        "ws_error": ws.error,
        "errors": [f"#{e.index} {e.request_id or '-'}: {e.error}" for e in ems if e.outcome == "error"][:10],
    }


def print_summary(s: dict[str, Any]) -> None:
    o = s["outcomes"]
    lat = s["latency_ms"]
    print("\n=== loadsim summary ===")
    print(f"emergencies fired       : {s['requested']}; run took {s['wall_seconds']:.1f} s (sim speed {s['sim_speed']}x)")
    print(f"requests completed      : {s['completed']}  (handed over)")
    print(f"queued (waiting_for_unit): {s['queued']}  ({s['queued_completed']} of them completed)")
    print(f"no suitable hospital    : {o.get('no_suitable_hospital', 0)}")
    print(f"timed out / errors      : {o.get('timed_out', 0)} / {o.get('error', 0)}")
    print(f"vitals posted           : {s['vitals_posted']}   pickup lost race to auto-pickup: {s['pickup_conflicts']}")
    print(f"\nAPI latency over {s['api_requests']} calls (ms): p50 {lat['p50']:.1f}  p95 {lat['p95']:.1f}  max {lat['max']:.1f}")
    for label, st in s["latency_ms_by_endpoint"].items():
        print(f"  {label:<36} n={st['n']:<5} p50 {st['p50']:7.1f}  p95 {st['p95']:7.1f}  max {st['max']:7.1f}")
    sim, wall = s["dispatch_to_handover_sim_s"], s["dispatch_to_handover_wall_s"]
    if sim["n"]:
        print(f"\ndispatch -> handover (simulated): p50 {sim['p50']:.0f} s  p95 {sim['p95']:.0f} s  max {sim['max']:.0f} s"
              f"   ({sim['p50'] / 60:.1f} / {sim['p95'] / 60:.1f} / {sim['max'] / 60:.1f} min)")
        print(f"dispatch -> handover (real wall): p50 {wall['p50']:.1f} s  p95 {wall['p95']:.1f} s  max {wall['max']:.1f} s")
        print("  (approximate: timed on this client, so each figure includes up to one poll interval "
              "and any wait for a free unit)")
        if s.get("sim_speed_changed"):
            print("  WARNING: the sim speed changed during the run, so the simulated-time figures are off")
    else:
        print("\ndispatch -> handover: no request completed")
    events = ", ".join(f"{k}={v}" for k, v in sorted(s["ws_events"].items())) or "none"
    print(f"\nWebSocket events by type: {events}")
    if s["ws_error"]:
        print(f"WebSocket problem: {s['ws_error']}")
    for line in s["errors"]:
        print(f"error {line}")


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="Load simulator for a Nexus server. Writes lots of test data; use a dev instance.")
    p.add_argument("--base-url", default=DEFAULT_BASE_URL)
    p.add_argument("--ws-url", default=None, help="full WebSocket URL if it is not <base>/api/v1/ws")
    p.add_argument("--count", type=int, default=10, help="number of emergencies (default 10)")
    p.add_argument("--rate", type=float, default=1.0, help="new emergencies per second (default 1)")
    p.add_argument("--speed", type=int, choices=SIM_SPEEDS, default=None,
                   help="set the simulation speed with PUT /sim first (1, 5 or 20). Left as is when omitted")
    p.add_argument("--vitals-prob", type=float, default=0.5, help="chance (0..1) of posting vitals per emergency")
    p.add_argument("--timeout", type=float, default=900.0, help="real seconds allowed per emergency before giving up")
    p.add_argument("--poll-interval", type=float, default=0.5, help="seconds between status polls per emergency")
    p.add_argument("--http-timeout", type=float, default=30.0)
    p.add_argument("--seed", type=int, default=None, help="random seed for repeatable runs")
    p.add_argument("--json-out", default=None, help="also write the summary as JSON to this path")
    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.count < 1 or args.rate <= 0:
        print("--count must be >= 1 and --rate > 0", file=sys.stderr)
        return 2
    code, _ = asyncio.run(run(args))
    return code


if __name__ == "__main__":
    raise SystemExit(main())
