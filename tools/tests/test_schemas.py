"""The JSON Schemas must accept the examples printed in docs/API.md and reject broken data."""

import copy

import pytest

from nexus_common import load_validators, schema_errors

V = load_validators()

HOSPITAL = {"id": "aiims", "name": "AIIMS Delhi", "area": "Ansari Nagar", "lat": 28.5672, "lng": 77.2100,
            "specialties": ["cardiac", "stroke", "trauma", "burns", "breathing", "maternity"],
            "capacity": 40, "free_beds": 17}
AMBULANCE = {"id": "amb01", "callsign": "DL-AMB-01", "lat": 28.61, "lng": 77.21, "state": "available", "request_id": None}
VITALS = {"heart_rate": 112, "systolic": 90, "diastolic": 60, "spo2": 94, "note": "Sweating", "at": "2026-11-28T11:50:04Z"}
REQUEST = {"id": "NX-1001", "patient_name": "Asha", "age": 52, "condition": "cardiac", "severity": "critical",
           "notes": "Chest pain", "lat": 28.6315, "lng": 77.2167, "status": "dispatched", "hospital_id": "aiims",
           "ambulance_id": "amb04", "waiting_for_unit": False, "created_at": "2026-11-28T11:49:00Z",
           "timeline": {"requested": "2026-11-28T11:49:00Z", "dispatched": "2026-11-28T11:49:03Z"},
           "vitals": [], "eta_to_patient_s": 312.4, "eta_to_hospital_s": 840.0}
MATCH = {"hospital_id": "aiims", "distance_km": 7.2, "eta_seconds": 1210.0, "eta_score": 0.55,
         "specialty_score": 1.0, "bed_score": 1.0, "score": 0.82, "suitable": True}
ERROR = {"error": {"code": "conflict", "message": "already dispatched"}}


@pytest.mark.parametrize("schema,doc", [
    ("hospital", HOSPITAL), ("ambulance", AMBULANCE), ("vitals", VITALS), ("request", REQUEST),
    ("hospital_match", MATCH), ("error", ERROR), ("health", {"ok": True, "version": "0.1.0"}), ("sim", {"speed": 5}),
    ("ws_snapshot", {"type": "snapshot", "hospitals": [HOSPITAL], "ambulances": [AMBULANCE], "requests": [REQUEST], "sim": {"speed": 5}}),
    ("ws_ambulances", {"type": "ambulances", "ambulances": [AMBULANCE]}),
    ("ws_request", {"type": "request", "request": REQUEST}),
    ("ws_hospital", {"type": "hospital", "hospital": HOSPITAL}),
    ("ws_sim", {"type": "sim", "speed": 20}),
])
def test_contract_examples_validate(schema, doc):
    assert schema_errors(V[schema], doc) == []


def test_unqueued_request_with_nulls_validates():
    r = copy.deepcopy(REQUEST)
    r.update(age=None, hospital_id=None, ambulance_id=None, status="requested", eta_to_patient_s=None,
             eta_to_hospital_s=None, timeline={"requested": r["created_at"]})
    assert schema_errors(V["request"], r) == []
    v = dict(VITALS, heart_rate=None, systolic=None, diastolic=None, spo2=None)
    assert schema_errors(V["vitals"], v) == []


def break_(doc, **changes):
    out = copy.deepcopy(doc)
    for k, v in changes.items():
        if v is KeyError:
            out.pop(k)
        else:
            out[k] = v
    return out


@pytest.mark.parametrize("schema,doc", [
    ("hospital", break_(HOSPITAL, free_beds=-1)),
    ("hospital", break_(HOSPITAL, specialties=["cardiac", "magic"])),
    ("hospital", break_(HOSPITAL, area=KeyError)),
    ("ambulance", break_(AMBULANCE, state="flying")),
    ("ambulance", break_(AMBULANCE, request_id=7)),
    ("vitals", break_(VITALS, spo2=101)),
    ("vitals", break_(VITALS, at="yesterday")),
    ("request", break_(REQUEST, id="1001")),
    ("request", break_(REQUEST, status="teleported")),
    ("request", break_(REQUEST, waiting_for_unit="no")),
    ("request", break_(REQUEST, timeline={"flying": "2026-11-28T11:49:00Z"})),
    ("request", break_(REQUEST, vitals=[{"heart_rate": 1}])),
    ("request", break_(REQUEST, eta_to_patient_s="soon")),
    ("hospital_match", break_(MATCH, score=1.5)),
    ("hospital_match", break_(MATCH, suitable=KeyError)),
    ("error", {"error": {"code": "teapot", "message": "x"}}),
    ("error", {"message": "x"}),
    ("sim", {"speed": 7}),
    ("ws_snapshot", {"type": "snapshot", "hospitals": [], "ambulances": [], "requests": []}),
    ("ws_request", {"type": "hospital", "request": REQUEST}),
])
def test_broken_documents_are_rejected(schema, doc):
    assert schema_errors(V[schema], doc) != []


def test_unknown_extra_fields_are_allowed():
    # docs/API.md: "clients must ignore fields they do not know".
    assert schema_errors(V["hospital"], dict(HOSPITAL, rating=4.5)) == []
