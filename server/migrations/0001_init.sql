-- Nexus schema v1 (SQLite). Mirrors docs/API.md.
-- Timestamps are ISO-8601 UTC text. Booleans are 0/1 integers.

PRAGMA foreign_keys = ON;

CREATE TABLE hospitals (
    id          TEXT PRIMARY KEY,
    name        TEXT NOT NULL,
    area        TEXT NOT NULL,
    lat         REAL NOT NULL CHECK (lat BETWEEN -90 AND 90),
    lng         REAL NOT NULL CHECK (lng BETWEEN -180 AND 180),
    capacity    INTEGER NOT NULL CHECK (capacity >= 0),
    free_beds   INTEGER NOT NULL CHECK (free_beds >= 0 AND free_beds <= capacity)
);

CREATE TABLE hospital_specialties (
    hospital_id TEXT NOT NULL REFERENCES hospitals(id) ON DELETE CASCADE,
    condition   TEXT NOT NULL
                CHECK (condition IN ('cardiac','stroke','trauma','burns','breathing','maternity')),
    PRIMARY KEY (hospital_id, condition)
);

CREATE TABLE ambulances (
    id          TEXT PRIMARY KEY,
    callsign    TEXT NOT NULL UNIQUE,
    lat         REAL NOT NULL,
    lng         REAL NOT NULL,
    state       TEXT NOT NULL DEFAULT 'available'
                CHECK (state IN ('available','to_scene','at_scene','to_hospital','at_hospital','busy')),
    request_id  TEXT REFERENCES requests(id) ON DELETE SET NULL
);

CREATE TABLE requests (
    id               TEXT PRIMARY KEY,          -- 'NX-1001'
    seq              INTEGER NOT NULL UNIQUE,   -- 1001, 1002, ...
    patient_name     TEXT NOT NULL,
    age              INTEGER CHECK (age IS NULL OR age BETWEEN 0 AND 130),
    condition        TEXT NOT NULL
                     CHECK (condition IN ('cardiac','stroke','trauma','burns','breathing','maternity','other')),
    severity         TEXT NOT NULL CHECK (severity IN ('critical','serious','stable')),
    notes            TEXT NOT NULL DEFAULT '',
    lat              REAL NOT NULL,
    lng              REAL NOT NULL,
    status           TEXT NOT NULL DEFAULT 'requested'
                     CHECK (status IN ('requested','dispatched','en_route','arrived','handed_over')),
    hospital_id      TEXT REFERENCES hospitals(id),
    ambulance_id     TEXT REFERENCES ambulances(id),
    waiting_for_unit INTEGER NOT NULL DEFAULT 0 CHECK (waiting_for_unit IN (0,1)),
    scene_dwell_s    REAL NOT NULL DEFAULT 0,
    created_at       TEXT NOT NULL
);

CREATE INDEX idx_requests_status ON requests(status);
CREATE INDEX idx_requests_hospital ON requests(hospital_id);

CREATE TABLE request_timeline (
    request_id  TEXT NOT NULL REFERENCES requests(id) ON DELETE CASCADE,
    status      TEXT NOT NULL
                CHECK (status IN ('requested','dispatched','en_route','arrived','handed_over')),
    at          TEXT NOT NULL,
    PRIMARY KEY (request_id, status)
);

CREATE TABLE vitals (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    request_id  TEXT NOT NULL REFERENCES requests(id) ON DELETE CASCADE,
    heart_rate  INTEGER CHECK (heart_rate IS NULL OR heart_rate BETWEEN 0 AND 300),
    systolic    INTEGER CHECK (systolic IS NULL OR systolic BETWEEN 0 AND 300),
    diastolic   INTEGER CHECK (diastolic IS NULL OR diastolic BETWEEN 0 AND 200),
    spo2        INTEGER CHECK (spo2 IS NULL OR spo2 BETWEEN 0 AND 100),
    note        TEXT NOT NULL DEFAULT '',
    at          TEXT NOT NULL
);

CREATE INDEX idx_vitals_request ON vitals(request_id, at);

-- Single-row table for simulation settings.
CREATE TABLE sim_state (
    id     INTEGER PRIMARY KEY CHECK (id = 1),
    speed  INTEGER NOT NULL DEFAULT 5 CHECK (speed IN (1,5,20))
);

INSERT INTO sim_state (id, speed) VALUES (1, 5);
