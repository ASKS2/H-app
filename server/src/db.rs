//! SQLite persistence. The schema is `migrations/0001_init.sql`.
//!
//! The in-memory [`World`](crate::world::World) is the source of truth while the
//! server runs; the database holds the same state so a restart loses nothing.

use std::error::Error;

use rusqlite::{params, Connection};

use crate::geo::LatLng;
use crate::models::*;
use crate::world::{Changes, Req, Stored, Unit, World};

pub type DbResult<T> = Result<T, Box<dyn Error + Send + Sync>>;

const MIGRATION_0001: &str = include_str!("../migrations/0001_init.sql");

pub struct Db {
    conn: Connection,
}

fn corrupt(what: &str, value: &str) -> Box<dyn Error + Send + Sync> {
    format!("database holds an unknown {what}: {value}").into()
}

impl Db {
    /// Opens (creating if needed) the database and applies pending migrations.
    /// Use `":memory:"` for a throwaway database.
    pub fn open(path: &str) -> DbResult<Db> {
        let conn = if path == ":memory:" {
            Connection::open_in_memory()?
        } else {
            Connection::open(path)?
        };
        // Durability across a process crash is enough for a demo, so skip fsyncs.
        conn.execute_batch(
            "PRAGMA journal_mode = WAL; PRAGMA synchronous = OFF; PRAGMA foreign_keys = ON;",
        )?;
        let version: i64 = conn.query_row("PRAGMA user_version", [], |r| r.get(0))?;
        if version < 1 {
            conn.execute_batch(&format!(
                "BEGIN;\n{MIGRATION_0001}\nPRAGMA user_version = 1;\nCOMMIT;"
            ))?;
        }
        Ok(Db { conn })
    }

    pub fn is_seeded(&self) -> DbResult<bool> {
        let n: i64 = self
            .conn
            .query_row("SELECT count(*) FROM hospitals", [], |r| r.get(0))?;
        Ok(n > 0)
    }

    /// Writes a freshly seeded world (hospitals, fleet, sim speed) in one transaction.
    pub fn save_seed(&mut self, world: &World) -> DbResult<()> {
        let tx = self.conn.transaction()?;
        for h in &world.hospitals {
            tx.execute(
                "INSERT INTO hospitals (id, name, area, lat, lng, capacity, free_beds) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                params![h.id, h.name, h.area, h.lat, h.lng, h.capacity, h.free_beds],
            )?;
            for c in &h.specialties {
                tx.execute(
                    "INSERT INTO hospital_specialties (hospital_id, condition) VALUES (?1, ?2)",
                    params![h.id, c.as_str()],
                )?;
            }
        }
        for u in &world.ambulances {
            tx.execute(
                "INSERT INTO ambulances (id, callsign, lat, lng, state, request_id) VALUES (?1, ?2, ?3, ?4, ?5, NULL)",
                params![u.id, u.callsign, u.pos.lat, u.pos.lng, u.state.as_str()],
            )?;
        }
        tx.execute(
            "UPDATE sim_state SET speed = ?1 WHERE id = 1",
            params![world.speed],
        )?;
        tx.commit()?;
        Ok(())
    }

    /// Writes what changed. Cheap when nothing did.
    pub fn apply(&mut self, c: &Changes) -> DbResult<()> {
        if c.persist_requests.is_empty()
            && c.ambulances.is_empty()
            && c.hospitals.is_empty()
            && c.sim.is_none()
        {
            return Ok(());
        }
        let tx = self.conn.transaction()?;
        // Requests and ambulances point at each other, so check constraints at commit.
        tx.execute_batch("PRAGMA defer_foreign_keys = ON")?;
        for h in &c.hospitals {
            tx.execute(
                "UPDATE hospitals SET free_beds = ?2 WHERE id = ?1",
                params![h.id, h.free_beds],
            )?;
        }
        for r in &c.persist_requests {
            tx.execute(
                "INSERT INTO requests (id, seq, patient_name, age, condition, severity, notes, lat, lng, status,
                                       hospital_id, ambulance_id, waiting_for_unit, scene_dwell_s, created_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15)
                 ON CONFLICT(id) DO UPDATE SET
                     status = excluded.status,
                     hospital_id = excluded.hospital_id,
                     ambulance_id = excluded.ambulance_id,
                     waiting_for_unit = excluded.waiting_for_unit,
                     scene_dwell_s = excluded.scene_dwell_s",
                params![
                    r.id,
                    r.seq,
                    r.patient_name,
                    r.age,
                    r.condition.as_str(),
                    r.severity.as_str(),
                    r.notes,
                    r.loc.lat,
                    r.loc.lng,
                    r.status.as_str(),
                    r.hospital_id,
                    r.ambulance_id,
                    r.waiting_for_unit,
                    r.scene_dwell,
                    r.created_at,
                ],
            )?;
            for &s in Status::ALL {
                if let Some(at) = r.timeline.get(s) {
                    tx.execute(
                        "INSERT OR REPLACE INTO request_timeline (request_id, status, at) VALUES (?1, ?2, ?3)",
                        params![r.id, s.as_str(), at],
                    )?;
                }
            }
            // Vitals are append-only: write the ones the table does not have yet.
            let stored: usize = tx.query_row(
                "SELECT count(*) FROM vitals WHERE request_id = ?1",
                params![r.id],
                |row| row.get::<_, i64>(0).map(|n| n as usize),
            )?;
            for v in r.vitals.iter().skip(stored) {
                tx.execute(
                    "INSERT INTO vitals (request_id, heart_rate, systolic, diastolic, spo2, note, at)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                    params![r.id, v.heart_rate, v.systolic, v.diastolic, v.spo2, v.note, v.at],
                )?;
            }
        }
        for a in &c.ambulances {
            tx.execute(
                "UPDATE ambulances SET lat = ?2, lng = ?3, state = ?4, request_id = ?5 WHERE id = ?1",
                params![a.id, a.lat, a.lng, a.state.as_str(), a.request_id],
            )?;
        }
        if let Some(speed) = c.sim {
            tx.execute(
                "UPDATE sim_state SET speed = ?1 WHERE id = 1",
                params![speed],
            )?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Loads everything needed to rebuild the world after a restart.
    pub fn load(&self) -> DbResult<Stored> {
        let mut hospitals = Vec::new();
        {
            let mut stmt = self.conn.prepare(
                "SELECT id, name, area, lat, lng, capacity, free_beds FROM hospitals ORDER BY rowid",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok(Hospital {
                    id: r.get(0)?,
                    name: r.get(1)?,
                    area: r.get(2)?,
                    lat: r.get(3)?,
                    lng: r.get(4)?,
                    specialties: Vec::new(),
                    capacity: r.get(5)?,
                    free_beds: r.get(6)?,
                })
            })?;
            for h in rows {
                hospitals.push(h?);
            }
        }
        {
            let mut stmt = self
                .conn
                .prepare("SELECT hospital_id, condition FROM hospital_specialties")?;
            let rows =
                stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?;
            for row in rows {
                let (hid, cond) = row?;
                let c = Condition::parse(&cond).ok_or_else(|| corrupt("condition", &cond))?;
                if let Some(h) = hospitals.iter_mut().find(|h| h.id == hid) {
                    h.specialties.push(c);
                }
            }
            // Canonical order, so the API output does not depend on row order.
            for h in &mut hospitals {
                h.specialties
                    .sort_by_key(|c| Condition::ALL.iter().position(|x| x == c));
            }
        }

        let mut ambulances = Vec::new();
        {
            let mut stmt = self.conn.prepare(
                "SELECT id, callsign, lat, lng, state, request_id FROM ambulances ORDER BY id",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, f64>(2)?,
                    r.get::<_, f64>(3)?,
                    r.get::<_, String>(4)?,
                    r.get::<_, Option<String>>(5)?,
                ))
            })?;
            for row in rows {
                let (id, callsign, lat, lng, state, request_id) = row?;
                let mut u = Unit::new(id, callsign, LatLng::new(lat, lng));
                u.state =
                    AmbState::parse(&state).ok_or_else(|| corrupt("ambulance state", &state))?;
                u.request_id = request_id;
                ambulances.push(u);
            }
        }

        let mut requests = Vec::new();
        {
            let mut stmt = self.conn.prepare(
                "SELECT id, seq, patient_name, age, condition, severity, notes, lat, lng, status,
                        hospital_id, ambulance_id, waiting_for_unit, scene_dwell_s, created_at
                 FROM requests ORDER BY seq",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, i64>(1)?,
                    r.get::<_, String>(2)?,
                    r.get::<_, Option<i64>>(3)?,
                    r.get::<_, String>(4)?,
                    r.get::<_, String>(5)?,
                    r.get::<_, String>(6)?,
                    r.get::<_, f64>(7)?,
                    r.get::<_, f64>(8)?,
                    r.get::<_, String>(9)?,
                    r.get::<_, Option<String>>(10)?,
                    r.get::<_, Option<String>>(11)?,
                    r.get::<_, bool>(12)?,
                    r.get::<_, f64>(13)?,
                    r.get::<_, String>(14)?,
                ))
            })?;
            for row in rows {
                let (
                    id,
                    seq,
                    patient_name,
                    age,
                    cond,
                    sev,
                    notes,
                    lat,
                    lng,
                    status,
                    hospital_id,
                    ambulance_id,
                    waiting,
                    dwell,
                    created_at,
                ) = row?;
                requests.push(Req {
                    id,
                    seq,
                    patient_name,
                    age,
                    condition: Condition::parse(&cond)
                        .ok_or_else(|| corrupt("condition", &cond))?,
                    severity: Severity::parse(&sev).ok_or_else(|| corrupt("severity", &sev))?,
                    notes,
                    loc: LatLng::new(lat, lng),
                    status: Status::parse(&status).ok_or_else(|| corrupt("status", &status))?,
                    hospital_id,
                    ambulance_id,
                    waiting_for_unit: waiting,
                    scene_dwell: dwell,
                    created_at,
                    timeline: Timeline::default(),
                    vitals: Vec::new(),
                });
            }
        }
        {
            let mut stmt = self
                .conn
                .prepare("SELECT request_id, status, at FROM request_timeline")?;
            let rows = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                ))
            })?;
            for row in rows {
                let (rid, status, at) = row?;
                let s = Status::parse(&status).ok_or_else(|| corrupt("status", &status))?;
                if let Some(r) = requests.iter_mut().find(|r| r.id == rid) {
                    r.timeline.set(s, at);
                }
            }
        }
        {
            let mut stmt = self.conn.prepare(
                "SELECT request_id, heart_rate, systolic, diastolic, spo2, note, at FROM vitals ORDER BY id",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    Vitals {
                        heart_rate: r.get(1)?,
                        systolic: r.get(2)?,
                        diastolic: r.get(3)?,
                        spo2: r.get(4)?,
                        note: r.get(5)?,
                        at: r.get(6)?,
                    },
                ))
            })?;
            for row in rows {
                let (rid, v) = row?;
                if let Some(r) = requests.iter_mut().find(|r| r.id == rid) {
                    r.vitals.push(v);
                }
            }
        }

        let speed: u32 =
            self.conn
                .query_row("SELECT speed FROM sim_state WHERE id = 1", [], |r| r.get(0))?;
        Ok(Stored {
            hospitals,
            ambulances,
            requests,
            speed,
        })
    }
}
