"""TEST DOUBLE: a small fake of the Nexus API contract (docs/API.md).

This is NOT the real Nexus server. It exists so the other tools in this folder can be
developed, demoed and tested without Rust, SQLite or a network. It uses only the Python
standard library (http.server, threading and a hand-rolled WebSocket frame writer).

It implements the endpoints, the simulation rules (haversine, road factor, 30 km/h,
scoring weights, queueing) and the WebSocket events closely enough for the tools, but it
keeps everything in memory, has no persistence, and takes shortcuts a real server must not
(for example it keeps no per-client state beyond an event queue and never validates frame masks).

Run it by hand::

    python mock_server.py --port 8080 --tick-interval 0.05

``--fault NAME`` makes the double deliberately violate the contract so tests can prove that
``check_contract.py`` notices. Faults: ``bad_state``, ``no_conflict``, ``bad_order``.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import queue
import random
import re
import select
import struct
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Callable

from nexus_common import (
    API_PREFIX,
    BEDS_FOR_FULL_SCORE,
    CONDITIONS,
    ETA_CUTOFF_MINUTES,
    LAT_MAX,
    LAT_MIN,
    LNG_MAX,
    LNG_MIN,
    SEVERITIES,
    SIM_SPEEDS,
    WEIGHT_BEDS,
    WEIGHT_ETA,
    WEIGHT_SPECIALTY,
    eta_seconds,
    haversine_m,
)

BANNER = "NEXUS MOCK SERVER - TEST DOUBLE, NOT THE REAL SERVER"
VERSION = "mock-0.1"
FAULTS = {"bad_state", "no_conflict", "bad_order"}

_C, _ST, _T, _BU, _BR, _M = "cardiac", "stroke", "trauma", "burns", "breathing", "maternity"
# (id, name, area, lat, lng, specialties, capacity) - the seed in lib/data/delhi_data.dart.
HOSPITAL_SEED = [
    ("aiims", "AIIMS Delhi", "Ansari Nagar", 28.5672, 77.2100, [_C, _ST, _T, _BU, _BR, _M], 40),
    ("safdarjung", "Safdarjung Hospital", "Ansari Nagar West", 28.5686, 77.2067, [_C, _T, _BU, _BR, _M], 36),
    ("gangaram", "Sir Ganga Ram Hospital", "Rajinder Nagar", 28.6384, 77.1888, [_C, _ST, _T, _BR, _M], 30),
    ("lnjp", "Lok Nayak Hospital", "Delhi Gate", 28.6366, 77.2394, [_T, _BU, _BR, _M], 34),
    ("rml", "Dr RML Hospital", "Baba Kharak Singh Marg", 28.6258, 77.2007, [_C, _ST, _T, _M], 28),
    ("maxsaket", "Max Super Speciality Hospital", "Saket", 28.5276, 77.2119, [_C, _ST, _T, _BR], 26),
    ("escorts", "Fortis Escorts Heart Institute", "Okhla", 28.5603, 77.2740, [_C, _ST], 20),
    ("apollo", "Indraprastha Apollo Hospital", "Sarita Vihar", 28.5411, 77.2837, [_C, _ST, _T, _BR, _M], 30),
    ("blk", "BLK-Max Super Speciality Hospital", "Pusa Road", 28.6439, 77.1795, [_C, _ST, _BR, _M], 24),
    ("gtb", "GTB Hospital", "Dilshad Garden", 28.6838, 77.3068, [_T, _BU, _BR], 28),
    ("medanta", "Medanta - The Medicity", "Gurugram", 28.4396, 77.0427, [_C, _ST, _T], 26),
]

SEVERITY_RANK = {s: i for i, s in enumerate(SEVERITIES)}
STEP_MPS = (30 / 3.6) / 1.4  # straight-line metres per simulated second
AUTO_PICKUP_S = 15.0
BED_DRIFT_EVERY_S = 25.0
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


class ApiError(Exception):
    def __init__(self, status: int, code: str, message: str):
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _is_int(v: Any) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def _is_num(v: Any) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool)


class MockNexus:
    """The in-memory world plus its simulation. All public methods take ``self.lock``."""

    def __init__(self, seed: int = 1, faults: set[str] | None = None):
        self.rng = random.Random(seed)
        self.faults = set(faults or ())
        unknown = self.faults - FAULTS
        if unknown:
            raise ValueError(f"unknown fault(s): {sorted(unknown)}")
        self.lock = threading.RLock()
        self.speed = 5
        self.counter = 1000
        self.bed_timer = 0.0
        self.subscribers: list[queue.Queue[str | None]] = []
        self.hospitals: list[dict[str, Any]] = []
        for hid, name, area, lat, lng, spec, cap in HOSPITAL_SEED:
            free = max(0, min(cap, 3 + self.rng.randrange(round(cap * 0.45))))
            self.hospitals.append(dict(id=hid, name=name, area=area, lat=lat, lng=lng,
                                       specialties=list(spec), capacity=cap, free_beds=free))
        self.ambulances: list[dict[str, Any]] = []
        for i in range(15):
            n = f"{i + 1:02d}"
            amb = dict(id=f"amb{n}", callsign=f"DL-AMB-{n}", lat=self.rng.uniform(LAT_MIN, LAT_MAX),
                       lng=self.rng.uniform(LNG_MIN, LNG_MAX), state="available", request_id=None,
                       _busy=0.0, _target=None)
            if i % 5 == 4:
                amb["state"], amb["_busy"] = "busy", 60 + self.rng.randrange(240)
            self.ambulances.append(amb)
        self.requests: list[dict[str, Any]] = []  # insertion order, oldest first
        self._last_sent: dict[str, tuple] = {}

    # ------------------------------------------------------------- lookups
    def _hospital(self, hid: Any) -> dict[str, Any] | None:
        return next((h for h in self.hospitals if h["id"] == hid), None)

    def _ambulance(self, aid: Any) -> dict[str, Any] | None:
        return next((a for a in self.ambulances if a["id"] == aid), None)

    def _request(self, rid: str) -> dict[str, Any]:
        r = next((r for r in self.requests if r["id"] == rid), None)
        if r is None:
            raise ApiError(404, "not_found", f"request {rid} not found")
        return r

    # ------------------------------------------------------- serialisation
    @staticmethod
    def hospital_json(h: dict[str, Any]) -> dict[str, Any]:
        return {k: h[k] for k in ("id", "name", "area", "lat", "lng", "specialties", "capacity", "free_beds")}

    def ambulance_json(self, a: dict[str, Any]) -> dict[str, Any]:
        out = {k: a[k] for k in ("id", "callsign", "lat", "lng", "state", "request_id")}
        if "bad_state" in self.faults and a["id"] == "amb01":
            out["state"] = "flying"
        return out

    def request_json(self, r: dict[str, Any]) -> dict[str, Any]:
        amb, hosp = self._ambulance(r["ambulance_id"]), self._hospital(r["hospital_id"])
        done = r["status"] in ("arrived", "handed_over")
        to_patient: float | None = None
        to_hospital: float | None = None
        if amb is not None:
            to_patient = 0.0 if done or amb["state"] != "to_scene" else eta_seconds(
                haversine_m(amb["lat"], amb["lng"], r["lat"], r["lng"]))
        if hosp is not None:
            if done:
                to_hospital = 0.0
            elif amb is not None and amb["state"] == "to_hospital":
                to_hospital = eta_seconds(haversine_m(amb["lat"], amb["lng"], hosp["lat"], hosp["lng"]))
            else:
                to_hospital = eta_seconds(haversine_m(r["lat"], r["lng"], hosp["lat"], hosp["lng"]))
        return {
            "id": r["id"], "patient_name": r["patient_name"], "age": r["age"], "condition": r["condition"],
            "severity": r["severity"], "notes": r["notes"], "lat": r["lat"], "lng": r["lng"],
            "status": r["status"], "hospital_id": r["hospital_id"], "ambulance_id": r["ambulance_id"],
            "waiting_for_unit": r["waiting_for_unit"], "created_at": r["created_at"],
            "timeline": dict(r["timeline"]), "vitals": [dict(v) for v in r["vitals"]],
            "eta_to_patient_s": to_patient, "eta_to_hospital_s": to_hospital,
        }

    def snapshot(self) -> dict[str, Any]:
        return {
            "type": "snapshot",
            "hospitals": [self.hospital_json(h) for h in self.hospitals],
            "ambulances": [self.ambulance_json(a) for a in self.ambulances],
            "requests": [self.request_json(r) for r in reversed(self.requests)],
            "sim": {"speed": self.speed},
        }

    # ------------------------------------------------------------ pub/sub
    def subscribe(self) -> tuple[queue.Queue[str | None], str]:
        with self.lock:
            q: queue.Queue[str | None] = queue.Queue()
            self.subscribers.append(q)
            return q, json.dumps(self.snapshot())

    def unsubscribe(self, q: queue.Queue[str | None]) -> None:
        with self.lock:
            if q in self.subscribers:
                self.subscribers.remove(q)

    def _publish(self, event: dict[str, Any]) -> None:
        text = json.dumps(event)
        for q in self.subscribers:
            q.put(text)

    def close_subscribers(self) -> None:
        with self.lock:
            for q in self.subscribers:
                q.put(None)

    # ------------------------------------------------------------ matching
    def matches(self, r: dict[str, Any]) -> list[dict[str, Any]]:
        out = []
        for h in self.hospitals:
            dist = haversine_m(r["lat"], r["lng"], h["lat"], h["lng"])
            eta = eta_seconds(dist)
            eta_score = min(1.0, max(0.0, 1 - (eta / 60) / ETA_CUTOFF_MINUTES))
            supported = r["condition"] == "other" or r["condition"] in h["specialties"]
            specialty = 1.0 if supported else 0.0
            beds = 0.0 if h["free_beds"] <= 0 else min(1.0, max(0.0, h["free_beds"] / BEDS_FOR_FULL_SCORE))
            out.append({
                "hospital_id": h["id"], "distance_km": dist / 1000, "eta_seconds": eta,
                "eta_score": eta_score, "specialty_score": specialty, "bed_score": beds,
                "score": WEIGHT_ETA * eta_score + WEIGHT_SPECIALTY * specialty + WEIGHT_BEDS * beds,
                "suitable": specialty > 0 and h["free_beds"] > 0,
            })
        out.sort(key=lambda m: (not m["suitable"], -m["score"]))
        if "bad_order" in self.faults:
            out.reverse()
        return out

    # ------------------------------------------------------------- commands
    def create_request(self, body: dict[str, Any]) -> dict[str, Any]:
        name = body.get("patient_name", "")
        if not isinstance(name, str):
            raise ApiError(400, "bad_request", "patient_name must be a string")
        age = body.get("age")
        if age is not None and not (_is_int(age) and 0 <= age <= 130):
            raise ApiError(400, "bad_request", "age must be an integer 0..130 or null")
        if body.get("condition") not in CONDITIONS:
            raise ApiError(400, "bad_request", f"condition must be one of {CONDITIONS}")
        if body.get("severity") not in SEVERITIES:
            raise ApiError(400, "bad_request", f"severity must be one of {SEVERITIES}")
        notes = body.get("notes", "")
        if not isinstance(notes, str):
            raise ApiError(400, "bad_request", "notes must be a string")
        lat, lng = body.get("lat"), body.get("lng")
        if not (_is_num(lat) and _is_num(lng) and -90 <= lat <= 90 and -180 <= lng <= 180):
            raise ApiError(400, "bad_request", "lat and lng must be numbers in range")
        with self.lock:
            self.counter += 1
            now = _now()
            r = dict(id=f"NX-{self.counter}", patient_name=name.strip() or "Unknown patient", age=age,
                     condition=body["condition"], severity=body["severity"], notes=notes.strip(),
                     lat=float(lat), lng=float(lng), status="requested", hospital_id=None,
                     ambulance_id=None, waiting_for_unit=False, created_at=now,
                     timeline={"requested": now}, vitals=[], _dwell=0.0)
            self.requests.append(r)
            self._publish({"type": "request", "request": self.request_json(r)})
            return self.request_json(r)

    def dispatch(self, rid: str, body: dict[str, Any]) -> dict[str, Any]:
        hid = body.get("hospital_id")
        if not isinstance(hid, str):
            raise ApiError(400, "bad_request", "hospital_id is required")
        with self.lock:
            r = self._request(rid)
            h = self._hospital(hid)
            if h is None:
                raise ApiError(404, "not_found", f"hospital {hid} not found")
            if r["hospital_id"] is not None:
                if "no_conflict" in self.faults:
                    return self.request_json(r)
                raise ApiError(409, "conflict", f"request {rid} is already dispatched")
            r["hospital_id"] = hid
            h["free_beds"] = max(0, h["free_beds"] - 1)
            self._assign(r)
            self._publish({"type": "hospital", "hospital": self.hospital_json(h)})
            self._publish({"type": "request", "request": self.request_json(r)})
            return self.request_json(r)

    def pickup(self, rid: str) -> dict[str, Any]:
        with self.lock:
            r = self._request(rid)
            amb = self._ambulance(r["ambulance_id"])
            # The unit must be at the patient and still on this request (a handed-over request
            # keeps its ambulance_id, and that unit may be at another patient by now).
            if amb is None or amb["state"] != "at_scene" or amb["request_id"] != r["id"]:
                raise ApiError(409, "conflict", "the unit is not at the scene")
            self._pickup(r, amb)
            return self.request_json(r)

    def add_vitals(self, rid: str, body: dict[str, Any]) -> dict[str, Any]:
        limits = {"heart_rate": 300, "systolic": 300, "diastolic": 200, "spo2": 100}
        v: dict[str, Any] = {}
        for key, top in limits.items():
            val = body.get(key)
            if val is not None and not (_is_int(val) and 0 <= val <= top):
                raise ApiError(400, "bad_request", f"{key} must be an integer 0..{top} or null")
            v[key] = val
        note = body.get("note", "")
        if not isinstance(note, str):
            raise ApiError(400, "bad_request", "note must be a string")
        v["note"], v["at"] = note, _now()
        with self.lock:
            r = self._request(rid)
            r["vitals"].append(v)
            self._publish({"type": "request", "request": self.request_json(r)})
            return self.request_json(r)

    def handover(self, rid: str) -> dict[str, Any]:
        with self.lock:
            r = self._request(rid)
            if r["status"] != "arrived":
                raise ApiError(409, "conflict", "the request has not arrived at the hospital")
            r["status"] = "handed_over"
            r["timeline"]["handed_over"] = _now()
            amb = self._ambulance(r["ambulance_id"])
            if amb is not None:
                amb["state"], amb["request_id"], amb["_target"] = "available", None, None
            self._publish({"type": "request", "request": self.request_json(r)})
            return self.request_json(r)

    def patch_beds(self, hid: str, body: dict[str, Any]) -> dict[str, Any]:
        delta = body.get("delta")
        if not _is_int(delta):
            raise ApiError(400, "bad_request", "delta must be an integer")
        with self.lock:
            h = self._hospital(hid)
            if h is None:
                raise ApiError(404, "not_found", f"hospital {hid} not found")
            h["free_beds"] = max(0, min(h["capacity"], h["free_beds"] + delta))
            self._publish({"type": "hospital", "hospital": self.hospital_json(h)})
            return self.hospital_json(h)

    def set_speed(self, body: dict[str, Any]) -> dict[str, Any]:
        speed = body.get("speed")
        if not _is_int(speed) or speed not in SIM_SPEEDS:
            raise ApiError(400, "bad_request", f"speed must be one of {list(SIM_SPEEDS)}")
        with self.lock:
            self.speed = speed
            self._publish({"type": "sim", "speed": speed})
            return {"speed": speed}

    # ----------------------------------------------------------- simulation
    def _assign(self, r: dict[str, Any]) -> None:
        free = [a for a in self.ambulances if a["state"] == "available"]
        if not free:
            r["waiting_for_unit"] = True
            return
        best = min(free, key=lambda a: haversine_m(a["lat"], a["lng"], r["lat"], r["lng"]))
        best["state"], best["request_id"], best["_target"] = "to_scene", r["id"], None
        r["ambulance_id"], r["waiting_for_unit"], r["status"] = best["id"], False, "dispatched"
        r["timeline"]["dispatched"] = _now()

    def _pickup(self, r: dict[str, Any], amb: dict[str, Any]) -> None:
        amb["state"] = "to_hospital"
        r["status"] = "en_route"
        r["timeline"]["en_route"] = _now()
        self._publish({"type": "request", "request": self.request_json(r)})

    @staticmethod
    def _step(amb: dict[str, Any], lat: float, lng: float, dt: float, factor: float = 1.0) -> bool:
        step = STEP_MPS * factor * dt
        dist = haversine_m(amb["lat"], amb["lng"], lat, lng)
        if step >= dist:
            amb["lat"], amb["lng"] = lat, lng
            return True
        f = step / dist
        amb["lat"] += (lat - amb["lat"]) * f
        amb["lng"] += (lng - amb["lng"]) * f
        return False

    def tick(self, dt: float) -> None:
        with self.lock:
            for a in self.ambulances:
                self._move(a, dt)
            self.bed_timer += dt
            while self.bed_timer >= BED_DRIFT_EVERY_S:
                self.bed_timer -= BED_DRIFT_EVERY_S
                h = self.rng.choice(self.hospitals)
                h["free_beds"] = max(0, min(h["capacity"], h["free_beds"] + self.rng.choice((-1, 1))))
                self._publish({"type": "hospital", "hospital": self.hospital_json(h)})
            queued = sorted((r for r in self.requests if r["waiting_for_unit"] and r["hospital_id"]),
                            key=lambda r: (SEVERITY_RANK[r["severity"]], int(r["id"][3:])))
            for r in queued:
                self._assign(r)
            changed = []
            for a in self.ambulances:
                sig = (a["lat"], a["lng"], a["state"], a["request_id"])
                if self._last_sent.get(a["id"]) != sig:
                    self._last_sent[a["id"]] = sig
                    changed.append(self.ambulance_json(a))
            if changed:
                self._publish({"type": "ambulances", "ambulances": changed})
            for r in self.requests:
                # ETAs only change once a hospital or unit is attached; skip idle, undispatched requests.
                if r["status"] != "handed_over" and (r["hospital_id"] or r["ambulance_id"]):
                    self._publish({"type": "request", "request": self.request_json(r)})

    def _move(self, a: dict[str, Any], dt: float) -> None:
        state = a["state"]
        r = next((x for x in self.requests if x["id"] == a["request_id"]), None)
        if state == "available":
            if self.rng.random() < dt / 900:
                a["state"], a["_busy"] = "busy", 90 + self.rng.randrange(180)
                return
            if a["_target"] is None:
                a["_target"] = (self.rng.uniform(LAT_MIN, LAT_MAX), self.rng.uniform(LNG_MIN, LNG_MAX))
            if self._step(a, *a["_target"], dt, factor=0.5):
                a["_target"] = None
        elif state == "busy":
            a["_busy"] -= dt
            if a["_busy"] <= 0:
                a["state"] = "available"
        elif state == "to_scene":
            if r is None:
                a["state"] = "available"
            elif self._step(a, r["lat"], r["lng"], dt):
                a["state"], r["_dwell"] = "at_scene", 0.0
        elif state == "at_scene":
            if r is None:
                a["state"] = "available"
            else:
                r["_dwell"] += dt
                if r["_dwell"] >= AUTO_PICKUP_S:
                    self._pickup(r, a)
        elif state == "to_hospital":
            h = self._hospital(r["hospital_id"]) if r else None
            if r is None or h is None:
                a["state"] = "available"
            elif self._step(a, h["lat"], h["lng"], dt):
                a["state"], r["status"] = "at_hospital", "arrived"
                r["timeline"]["arrived"] = _now()
        # at_hospital: waits for POST /handover


# ----------------------------------------------------------------------- HTTP
def _ws_frame(payload: bytes, opcode: int = 0x1) -> bytes:
    n = len(payload)
    if n < 126:
        head = bytes([0x80 | opcode, n])
    elif n < 65536:
        head = bytes([0x80 | opcode, 126]) + struct.pack(">H", n)
    else:
        head = bytes([0x80 | opcode, 127]) + struct.pack(">Q", n)
    return head + payload


def _parse_client_frames(buf: bytes) -> tuple[list[tuple[int, bytes]], bytes]:
    """Split complete (masked) client frames off ``buf``. Returns (frames, leftover bytes)."""
    frames: list[tuple[int, bytes]] = []
    while len(buf) >= 2:
        opcode, masked, n, pos = buf[0] & 0x0F, bool(buf[1] & 0x80), buf[1] & 0x7F, 2
        if n == 126:
            if len(buf) < 4:
                break
            n, pos = struct.unpack(">H", buf[2:4])[0], 4
        elif n == 127:
            if len(buf) < 10:
                break
            n, pos = struct.unpack(">Q", buf[2:10])[0], 10
        mask = buf[pos:pos + 4] if masked else b""
        pos += 4 if masked else 0
        if len(buf) < pos + n:
            break
        payload = buf[pos:pos + n]
        if masked:
            payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        frames.append((opcode, payload))
        buf = buf[pos + n:]
    return frames, buf


Route = tuple[str, "re.Pattern[str]", Callable[..., Any], int]


def _routes(world: MockNexus) -> list[Route]:
    def route(method: str, pattern: str, fn: Callable[..., Any], status: int = 200) -> Route:
        return method, re.compile("^" + pattern + "$"), fn, status

    def matches(rid: str) -> Any:
        with world.lock:
            return world.matches(world._request(rid))

    def get_request(rid: str) -> Any:
        with world.lock:
            return world.request_json(world._request(rid))

    return [
        route("GET", "/health", lambda: {"ok": True, "version": VERSION}),
        route("GET", "/hospitals", lambda: [world.hospital_json(h) for h in world.hospitals]),
        route("PATCH", "/hospitals/([^/]+)/beds", lambda hid, body: world.patch_beds(hid, body)),
        route("GET", "/ambulances", lambda: [world.ambulance_json(a) for a in world.ambulances]),
        route("GET", "/requests", lambda: [world.request_json(r) for r in reversed(world.requests)]),
        route("POST", "/requests", lambda body: world.create_request(body), 201),
        route("GET", "/requests/([^/]+)", get_request),
        route("GET", "/requests/([^/]+)/matches", matches),
        route("POST", "/requests/([^/]+)/dispatch", lambda rid, body: world.dispatch(rid, body)),
        route("POST", "/requests/([^/]+)/pickup", lambda rid: world.pickup(rid)),
        route("POST", "/requests/([^/]+)/vitals", lambda rid, body: world.add_vitals(rid, body)),
        route("POST", "/requests/([^/]+)/handover", lambda rid: world.handover(rid)),
        route("GET", "/sim", lambda: {"speed": world.speed}),
        route("PUT", "/sim", lambda body: world.set_speed(body)),
    ]


def _make_handler(world: MockNexus) -> type[BaseHTTPRequestHandler]:
    routes = _routes(world)

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
        server_version = "NexusMock/0.1"

        def log_message(self, fmt: str, *args: Any) -> None:  # keep test output quiet
            pass

        # -- helpers
        def _send_json(self, status: int, payload: Any) -> None:
            data = json.dumps(payload).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _error(self, err: ApiError) -> None:
            self._send_json(err.status, {"error": {"code": err.code, "message": err.message}})

        def _read_body(self) -> Any:
            length = int(self.headers.get("Content-Length") or 0)
            raw = self.rfile.read(length) if length else b""
            if not raw:
                raise ApiError(400, "bad_request", "a JSON body is required")
            try:
                body = json.loads(raw)
            except ValueError:
                raise ApiError(400, "bad_request", "body is not valid JSON") from None
            if not isinstance(body, dict):
                raise ApiError(400, "bad_request", "body must be a JSON object")
            return body

        # -- dispatching
        def _handle(self, method: str) -> None:
            path = self.path.split("?", 1)[0]
            try:
                if method == "GET" and path == API_PREFIX + "/ws" and \
                        self.headers.get("Upgrade", "").lower() == "websocket":
                    return self._websocket()
                if not path.startswith(API_PREFIX + "/"):
                    raise ApiError(404, "not_found", f"no such route {path}")
                sub = path[len(API_PREFIX):]
                for m, pattern, fn, status in routes:
                    hit = pattern.match(sub)
                    if m != method or not hit:
                        continue
                    args = list(hit.groups())
                    if "body" in fn.__code__.co_varnames[: fn.__code__.co_argcount]:
                        args.append(self._read_body())
                    else:
                        length = int(self.headers.get("Content-Length") or 0)
                        if length:
                            self.rfile.read(length)  # drain unused body
                    return self._send_json(status, fn(*args))
                raise ApiError(404, "not_found", f"no such route {method} {path}")
            except ApiError as err:
                self._error(err)

        def do_GET(self) -> None: self._handle("GET")
        def do_POST(self) -> None: self._handle("POST")
        def do_PUT(self) -> None: self._handle("PUT")
        def do_PATCH(self) -> None: self._handle("PATCH")

        # -- websocket
        def _websocket(self) -> None:
            key = self.headers.get("Sec-WebSocket-Key")
            if not key:
                return self._error(ApiError(400, "bad_request", "missing Sec-WebSocket-Key"))
            accept = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest()).decode()
            self.wfile.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                              f"Connection: Upgrade\r\nSec-WebSocket-Accept: {accept}\r\n\r\n").encode())
            self.wfile.flush()
            self.close_connection = True
            sock = self.connection
            q, snapshot = world.subscribe()
            inbox = b""
            try:
                sock.sendall(_ws_frame(snapshot.encode()))
                while True:
                    try:
                        item = q.get(timeout=0.2)
                    except queue.Empty:
                        item = ""
                    if item is None:
                        sock.sendall(_ws_frame(struct.pack(">H", 1001), 0x8))
                        return
                    if item:
                        sock.sendall(_ws_frame(item.encode()))
                    if select.select([sock], [], [], 0)[0]:
                        data = sock.recv(4096)
                        if not data:
                            return
                        inbox += data
                        frames, inbox = _parse_client_frames(inbox)
                        for opcode, payload in frames:
                            if opcode == 0x8:  # close
                                sock.sendall(_ws_frame(payload[:2], 0x8))
                                return
                            if opcode == 0x9:  # ping -> pong
                                sock.sendall(_ws_frame(payload, 0xA))
            except OSError:
                return
            finally:
                world.unsubscribe(q)

    return Handler


class MockNexusServer:
    """Runs a ``MockNexus`` world behind HTTP + WebSocket on a background thread."""

    def __init__(self, host: str = "127.0.0.1", port: int = 0, seed: int = 1,
                 tick_interval: float = 0.25, faults: set[str] | None = None):
        self.world = MockNexus(seed=seed, faults=faults)
        self.tick_interval = tick_interval
        self.httpd = ThreadingHTTPServer((host, port), _make_handler(self.world))
        self.httpd.daemon_threads = True
        self._stop = threading.Event()
        self._threads: list[threading.Thread] = []

    @property
    def base_url(self) -> str:
        host, port = self.httpd.server_address[:2]
        return f"http://{host}:{port}"

    def start(self) -> "MockNexusServer":
        self._threads = [
            threading.Thread(target=self.httpd.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True),
            threading.Thread(target=self._sim_loop, daemon=True),
        ]
        for t in self._threads:
            t.start()
        return self

    def _sim_loop(self) -> None:
        # Contract: each tick advances 0.25 * speed simulated seconds. tick_interval only
        # changes how often a tick happens in real time (tests use a small value to run fast).
        while not self._stop.wait(self.tick_interval):
            self.world.tick(0.25 * self.world.speed)

    def stop(self) -> None:
        self._stop.set()
        self.world.close_subscribers()
        self.httpd.shutdown()
        self.httpd.server_close()
        for t in self._threads:
            t.join(timeout=2)

    def __enter__(self) -> "MockNexusServer":
        return self.start()

    def __exit__(self, *exc: object) -> None:
        self.stop()


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=BANNER)
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8080)
    p.add_argument("--seed", type=int, default=1, help="random seed for beds and fleet positions")
    p.add_argument("--tick-interval", type=float, default=0.25,
                   help="real seconds between simulation ticks (contract value is 0.25)")
    p.add_argument("--fault", action="append", default=[], choices=sorted(FAULTS),
                   help="deliberately break the contract (for testing check_contract.py)")
    args = p.parse_args(argv)
    srv = MockNexusServer(args.host, args.port, args.seed, args.tick_interval, set(args.fault)).start()
    print(f"*** {BANNER} ***")
    print(f"listening on {srv.base_url}  (API at {srv.base_url}{API_PREFIX}, WebSocket at /ws)")
    if args.fault:
        print(f"faults enabled: {', '.join(args.fault)}")
    try:
        while True:
            time.sleep(3600)
    except KeyboardInterrupt:
        print("\nstopping")
    finally:
        srv.stop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
