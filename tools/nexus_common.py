"""Shared helpers for the Nexus Python tools.

The tools talk to the Nexus server only over HTTP and WebSocket, as described in
``docs/API.md``. Nothing here imports server code.
"""

from __future__ import annotations

import json
import math
import re
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import httpx

DEFAULT_BASE_URL = "http://localhost:8080"
API_PREFIX = "/api/v1"

CONDITIONS = ["cardiac", "stroke", "trauma", "burns", "breathing", "maternity", "other"]
SEVERITIES = ["critical", "serious", "stable"]
SIM_SPEEDS = (1, 5, 20)

# Delhi demo area (docs/API.md and lib/data/delhi_data.dart).
LAT_MIN, LAT_MAX = 28.50, 28.70
LNG_MIN, LNG_MAX = 77.10, 77.30

# Simulation rules from docs/API.md.
EARTH_RADIUS_M = 6_371_000.0
ROAD_FACTOR = 1.4
AMBULANCE_SPEED_KMH = 30.0
ETA_CUTOFF_MINUTES = 45.0
BEDS_FOR_FULL_SCORE = 8
WEIGHT_ETA, WEIGHT_SPECIALTY, WEIGHT_BEDS = 0.4, 0.3, 0.3

_ID_RE = re.compile(r"NX-\d+")
SCHEMA_DIR = Path(__file__).resolve().parent / "schemas"


# --------------------------------------------------------------------- geometry
def haversine_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    p1, p2 = math.radians(lat1), math.radians(lat2)
    d_lat = math.radians(lat2 - lat1)
    d_lng = math.radians(lng2 - lng1)
    h = math.sin(d_lat / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(d_lng / 2) ** 2
    return 2 * EARTH_RADIUS_M * math.asin(min(1.0, math.sqrt(h)))


def eta_seconds(distance_m: float) -> float:
    return distance_m * ROAD_FACTOR / (AMBULANCE_SPEED_KMH / 3.6)


def percentile(values: list[float], pct: float) -> float:
    """Linear-interpolated percentile (pct in 0..100). Returns 0.0 for no data."""
    if not values:
        return 0.0
    ordered = sorted(values)
    if len(ordered) == 1:
        return ordered[0]
    rank = (len(ordered) - 1) * pct / 100.0
    lo = math.floor(rank)
    hi = math.ceil(rank)
    return ordered[lo] + (ordered[hi] - ordered[lo]) * (rank - lo)


# ------------------------------------------------------------------------- urls
def api_url(base_url: str) -> str:
    return base_url.rstrip("/") + API_PREFIX


def ws_url(base_url: str, override: str | None = None) -> str:
    """WebSocket URL. docs/API.md says ``GET /ws`` without spelling out the prefix, so it
    is assumed to live under the base path; ``override`` lets callers correct that."""
    if override:
        return override
    root = base_url.rstrip("/")
    if root.startswith("https://"):
        root = "wss://" + root[len("https://"):]
    elif root.startswith("http://"):
        root = "ws://" + root[len("http://"):]
    return root + API_PREFIX + "/ws"


# ------------------------------------------------------------------- HTTP client
@dataclass
class Reply:
    status: int
    body: Any  # parsed JSON, or the raw text when the body was not JSON
    latency_s: float
    method: str
    path: str
    is_json: bool = True

    @property
    def ok(self) -> bool:
        return 200 <= self.status < 300


@dataclass
class Api:
    """Thin async wrapper around httpx that never raises on HTTP errors and records latency."""

    base_url: str
    timeout: float = 30.0
    samples: list[tuple[str, float]] = field(default_factory=list)  # ("METHOD path-template", seconds)
    _client: httpx.AsyncClient | None = None

    async def __aenter__(self) -> "Api":
        self._client = httpx.AsyncClient(
            base_url=api_url(self.base_url),
            timeout=self.timeout,
            limits=httpx.Limits(max_connections=200, max_keepalive_connections=50),
        )
        return self

    async def __aexit__(self, *exc: object) -> None:
        if self._client is not None:
            await self._client.aclose()

    async def call(
        self,
        method: str,
        path: str,
        *,
        json_body: Any = None,
        raw_body: bytes | None = None,
        label: str | None = None,
    ) -> Reply:
        """Send a request. ``label`` is the endpoint template used for latency grouping."""
        assert self._client is not None, "use `async with Api(...)`"
        kwargs: dict[str, Any] = {}
        if raw_body is not None:
            kwargs["content"] = raw_body
            kwargs["headers"] = {"Content-Type": "application/json"}
        elif json_body is not None:
            kwargs["json"] = json_body
        start = time.perf_counter()
        resp = await self._client.request(method, path, **kwargs)
        elapsed = time.perf_counter() - start
        self.samples.append((f"{method} {label or _ID_RE.sub('{id}', path)}", elapsed))
        try:
            body: Any = resp.json()
            is_json = True
        except ValueError:
            body = resp.text
            is_json = False
        return Reply(resp.status_code, body, elapsed, method, path, is_json)

    async def get(self, path: str, **kw: Any) -> Reply:
        return await self.call("GET", path, **kw)

    async def post(self, path: str, body: Any = None, **kw: Any) -> Reply:
        return await self.call("POST", path, json_body=body, **kw)


# ----------------------------------------------------------------------- schemas
def load_validators() -> dict[str, Any]:
    """Load every schema in ``tools/schemas`` and return ``{name: Draft202012Validator}``.

    Schemas reference each other by file name (``"$ref": "vitals.json"``) and are resolved
    from the same directory, with no network access.
    """
    from jsonschema import Draft202012Validator
    from referencing import Registry, Resource
    from referencing.jsonschema import DRAFT202012

    docs = {p.stem: json.loads(p.read_text(encoding="utf-8")) for p in sorted(SCHEMA_DIR.glob("*.json"))}
    registry = Registry().with_resources(
        [(doc["$id"], Resource.from_contents(doc, default_specification=DRAFT202012)) for doc in docs.values()]
    )
    return {name: Draft202012Validator(doc, registry=registry) for name, doc in docs.items()}


def schema_errors(validator: Any, instance: Any, limit: int = 5) -> list[str]:
    errs = sorted(validator.iter_errors(instance), key=lambda e: list(e.absolute_path))
    out = []
    for e in errs[:limit]:
        where = "/".join(str(p) for p in e.absolute_path) or "(root)"
        out.append(f"{where}: {e.message}")
    if len(errs) > limit:
        out.append(f"... and {len(errs) - limit} more")
    return out


def random_patient_point(rng: Any) -> tuple[float, float]:
    return (rng.uniform(LAT_MIN, LAT_MAX), rng.uniform(LNG_MIN, LNG_MAX))
