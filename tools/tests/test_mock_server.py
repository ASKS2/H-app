"""The mock is a test double, but the other tests lean on it, so check its basics."""

import asyncio
import json

import httpx
import pytest

from mock_server import MockNexusServer
from nexus_common import api_url, ws_url


def client(srv):
    return httpx.Client(base_url=api_url(srv.base_url), timeout=10)


def make_request(c, **kw):
    body = dict(patient_name="T", condition="cardiac", severity="stable", notes="", lat=28.6, lng=77.2)
    body.update(kw)
    return c.post("/requests", json=body)


def test_rest_basics(mock):
    with client(mock) as c:
        assert c.get("/health").json()["ok"] is True
        assert len(c.get("/hospitals").json()) == 11
        assert len(c.get("/ambulances").json()) == 15
        r = make_request(c)
        assert r.status_code == 201 and r.json()["id"] == "NX-1001"
        assert make_request(c).json()["id"] == "NX-1002"
        assert [x["id"] for x in c.get("/requests").json()] == ["NX-1002", "NX-1001"]


def test_error_bodies(mock):
    with client(mock) as c:
        r = c.get("/requests/NX-5")
        assert r.status_code == 404 and r.json()["error"]["code"] == "not_found"
        assert make_request(c, condition="alien").status_code == 400
        rid = make_request(c).json()["id"]
        assert c.post(f"/requests/{rid}/handover").status_code == 409
        assert c.get("/nowhere").status_code == 404
        assert c.get("/health").status_code == 200  # still alive after errors


def test_queue_when_all_units_are_taken(mock):
    with client(mock) as c:
        hid = c.get(f"/requests/{make_request(c).json()['id']}/matches").json()[0]["hospital_id"]
        results = []
        for _ in range(14):  # 15 units, 3 busy -> at most 12 can be assigned
            rid = make_request(c).json()["id"]
            results.append(c.post(f"/requests/{rid}/dispatch", json={"hospital_id": hid}).json())
        queued = [r for r in results if r["waiting_for_unit"]]
        assert queued, "expected some requests to queue"
        assert all(r["status"] == "requested" and r["ambulance_id"] is None for r in queued)
        assert all(r["status"] == "dispatched" for r in results if not r["waiting_for_unit"])


def test_websocket_snapshot_events_and_ping(mock):
    from websockets.asyncio.client import connect

    async def go():
        async with connect(ws_url(mock.base_url)) as ws:
            first = json.loads(await asyncio.wait_for(ws.recv(), 5))
            assert first["type"] == "snapshot" and len(first["hospitals"]) == 11
            await asyncio.wait_for(await ws.ping(), 5)  # the double answers pings
            async with httpx.AsyncClient(base_url=api_url(mock.base_url)) as c:
                await c.put("/sim", json={"speed": 20})
            seen = set()
            for _ in range(500):
                seen.add(json.loads(await asyncio.wait_for(ws.recv(), 5))["type"])
                if "sim" in seen:
                    break
            assert "sim" in seen

    asyncio.run(go())


def test_unknown_fault_is_rejected():
    with pytest.raises(ValueError):
        MockNexusServer(faults={"nope"})
