//! The simulation world: hospitals, ambulances, requests and the rules that move
//! them. Ports `lib/state/nexus_store.dart`; the rules table in `docs/API.md`
//! is the spec.
//!
//! `World` is plain data plus methods and knows nothing about HTTP or SQLite.
//! Every mutation records what it touched; [`World::take_changes`] turns that
//! into the views to broadcast over the WebSocket and the rows to persist.

use std::collections::BTreeSet;
use std::mem;

use chrono::{SecondsFormat, Utc};
use rand::rngs::StdRng;
use rand::{Rng, SeedableRng};
use serde_json::{json, Value};

use crate::error::ApiError;
use crate::geo::{eta_seconds, meters, step_toward, LatLng};
use crate::matching::rank_hospitals;
use crate::models::*;
use crate::seed;

/// Simulated seconds an ambulance waits at the patient before auto-confirming pickup.
pub const AUTO_PICKUP_AFTER_S: f64 = 15.0;
/// Real-time length of one simulation tick.
pub const TICK_MS: u64 = 250;
/// Allowed simulation speeds.
pub const SPEEDS: [u32; 3] = [1, 5, 20];
pub const DEFAULT_SPEED: u32 = 5;
/// First request sequence number (`NX-1001`).
pub const FIRST_SEQ: i64 = 1001;
/// Simulated seconds between random bed-count changes.
const BED_DRIFT_EVERY_S: f64 = 25.0;

/// ISO-8601 UTC timestamp, second precision.
pub fn now_iso() -> String {
    Utc::now().to_rfc3339_opts(SecondsFormat::Secs, true)
}

/// An ambulance with its private simulation state.
#[derive(Debug, Clone)]
pub struct Unit {
    pub id: String,
    pub callsign: String,
    pub pos: LatLng,
    pub state: AmbState,
    pub request_id: Option<String>,
    /// Seconds left before a busy unit becomes available again.
    pub busy_remaining: f64,
    /// Where an idle unit is patrolling to.
    pub wander: Option<LatLng>,
}

impl Unit {
    pub fn new(id: String, callsign: String, pos: LatLng) -> Self {
        Unit {
            id,
            callsign,
            pos,
            state: AmbState::Available,
            request_id: None,
            busy_remaining: 0.0,
            wander: None,
        }
    }

    pub fn view(&self) -> Ambulance {
        Ambulance {
            id: self.id.clone(),
            callsign: self.callsign.clone(),
            lat: self.pos.lat,
            lng: self.pos.lng,
            state: self.state,
            request_id: self.request_id.clone(),
        }
    }
}

/// A request with its private simulation state.
#[derive(Debug, Clone)]
pub struct Req {
    pub id: String,
    pub seq: i64,
    pub patient_name: String,
    pub age: Option<i64>,
    pub condition: Condition,
    pub severity: Severity,
    pub notes: String,
    pub loc: LatLng,
    pub status: Status,
    pub hospital_id: Option<String>,
    pub ambulance_id: Option<String>,
    pub waiting_for_unit: bool,
    /// Simulated seconds the unit has been at the patient.
    pub scene_dwell: f64,
    pub created_at: String,
    pub timeline: Timeline,
    pub vitals: Vec<Vitals>,
}

impl Req {
    pub fn is_open(&self) -> bool {
        self.status != Status::HandedOver
    }
}

/// Everything loaded back from the database on startup.
pub struct Stored {
    pub hospitals: Vec<Hospital>,
    pub ambulances: Vec<Unit>,
    pub requests: Vec<Req>,
    pub speed: u32,
}

/// What changed since the last [`World::take_changes`] call.
#[derive(Debug, Default)]
pub struct Changes {
    pub ambulances: Vec<Ambulance>,
    /// Requests to broadcast, including the per-tick ETA refresh.
    pub requests: Vec<RequestView>,
    /// Requests whose stored fields really changed (a subset of `requests`).
    pub persist_requests: Vec<Req>,
    pub hospitals: Vec<Hospital>,
    pub sim: Option<u32>,
}

impl Changes {
    pub fn is_empty(&self) -> bool {
        self.ambulances.is_empty()
            && self.requests.is_empty()
            && self.hospitals.is_empty()
            && self.sim.is_none()
    }

    /// The WebSocket frames for these changes.
    pub fn messages(&self) -> Vec<String> {
        let mut out = Vec::new();
        if !self.ambulances.is_empty() {
            out.push(json!({ "type": "ambulances", "ambulances": self.ambulances }).to_string());
        }
        for r in &self.requests {
            out.push(json!({ "type": "request", "request": r }).to_string());
        }
        for h in &self.hospitals {
            out.push(json!({ "type": "hospital", "hospital": h }).to_string());
        }
        if let Some(speed) = self.sim {
            out.push(json!({ "type": "sim", "speed": speed }).to_string());
        }
        out
    }
}

pub struct World {
    pub hospitals: Vec<Hospital>,
    pub ambulances: Vec<Unit>,
    pub requests: Vec<Req>,
    pub speed: u32,
    bed_clock: f64,
    next_seq: i64,
    rng: StdRng,
    touched_amb: BTreeSet<usize>,
    touched_req: BTreeSet<usize>,
    touched_hosp: BTreeSet<usize>,
    eta_req: BTreeSet<usize>,
    sim_touched: bool,
}

fn not_found_request(id: &str) -> ApiError {
    ApiError::not_found(format!("request {id} not found"))
}

impl World {
    /// A fresh world: 11 hospitals, 15 ambulances, no requests.
    pub fn seeded(seed: u64) -> World {
        let mut rng = StdRng::seed_from_u64(seed);
        let hospitals = seed::seed_hospitals(&mut rng);
        let ambulances = seed::seed_ambulances(&mut rng, seed::FLEET_SIZE);
        World::build(hospitals, ambulances, Vec::new(), DEFAULT_SPEED, rng)
    }

    /// Rebuilds the world from what the database holds.
    pub fn restore(stored: Stored, seed: u64) -> World {
        let mut rng = StdRng::seed_from_u64(seed ^ (stored.requests.len() as u64).rotate_left(32));
        let mut ambulances = stored.ambulances;
        for u in &mut ambulances {
            if u.state == AmbState::Busy {
                u.busy_remaining = 60.0 + rng.gen_range(0..240) as f64;
            }
        }
        World::build(
            stored.hospitals,
            ambulances,
            stored.requests,
            stored.speed,
            rng,
        )
    }

    fn build(
        hospitals: Vec<Hospital>,
        ambulances: Vec<Unit>,
        requests: Vec<Req>,
        speed: u32,
        rng: StdRng,
    ) -> World {
        let next_seq = requests
            .iter()
            .map(|r| r.seq + 1)
            .max()
            .unwrap_or(FIRST_SEQ)
            .max(FIRST_SEQ);
        World {
            hospitals,
            ambulances,
            requests,
            speed,
            bed_clock: 0.0,
            next_seq,
            rng,
            touched_amb: BTreeSet::new(),
            touched_req: BTreeSet::new(),
            touched_hosp: BTreeSet::new(),
            eta_req: BTreeSet::new(),
            sim_touched: false,
        }
    }

    // ------------------------------------------------------------------ lookups

    pub fn hospital_idx(&self, id: &str) -> Option<usize> {
        self.hospitals.iter().position(|h| h.id == id)
    }

    pub fn ambulance_idx(&self, id: &str) -> Option<usize> {
        self.ambulances.iter().position(|a| a.id == id)
    }

    pub fn request_idx(&self, id: &str) -> Option<usize> {
        self.requests.iter().position(|r| r.id == id)
    }

    // --------------------------------------------------------------------- views

    pub fn hospital(&self, id: &str) -> Result<Hospital, ApiError> {
        self.hospital_idx(id)
            .map(|i| self.hospitals[i].clone())
            .ok_or_else(|| ApiError::not_found(format!("hospital {id} not found")))
    }

    pub fn request(&self, id: &str) -> Result<RequestView, ApiError> {
        let i = self.request_idx(id).ok_or_else(|| not_found_request(id))?;
        Ok(self.request_view(&self.requests[i]))
    }

    /// All requests, newest first.
    pub fn request_views(&self) -> Vec<RequestView> {
        self.requests
            .iter()
            .rev()
            .map(|r| self.request_view(r))
            .collect()
    }

    pub fn ambulance_views(&self) -> Vec<Ambulance> {
        self.ambulances.iter().map(Unit::view).collect()
    }

    pub fn snapshot(&self) -> Value {
        json!({
            "type": "snapshot",
            "hospitals": self.hospitals,
            "ambulances": self.ambulance_views(),
            "requests": self.request_views(),
            "sim": { "speed": self.speed },
        })
    }

    pub fn request_view(&self, r: &Req) -> RequestView {
        RequestView {
            id: r.id.clone(),
            patient_name: r.patient_name.clone(),
            age: r.age,
            condition: r.condition,
            severity: r.severity,
            notes: r.notes.clone(),
            lat: r.loc.lat,
            lng: r.loc.lng,
            status: r.status,
            hospital_id: r.hospital_id.clone(),
            ambulance_id: r.ambulance_id.clone(),
            waiting_for_unit: r.waiting_for_unit,
            created_at: r.created_at.clone(),
            timeline: r.timeline.clone(),
            vitals: r.vitals.clone(),
            eta_to_patient_s: self.eta_to_patient(r),
            eta_to_hospital_s: self.eta_to_hospital(r),
        }
    }

    /// Seconds until the ambulance reaches the patient (0 once there); null with no unit.
    fn eta_to_patient(&self, r: &Req) -> Option<f64> {
        let amb = &self.ambulances[self.ambulance_idx(r.ambulance_id.as_deref()?)?];
        if r.status != Status::HandedOver && amb.state == AmbState::ToScene {
            return Some(eta_seconds(amb.pos, r.loc));
        }
        Some(0.0)
    }

    /// Seconds until the patient reaches the chosen hospital (estimate if no unit yet).
    fn eta_to_hospital(&self, r: &Req) -> Option<f64> {
        let h = &self.hospitals[self.hospital_idx(r.hospital_id.as_deref()?)?];
        if matches!(r.status, Status::Arrived | Status::HandedOver) {
            return Some(0.0);
        }
        let amb = r
            .ambulance_id
            .as_deref()
            .and_then(|id| self.ambulance_idx(id))
            .map(|i| &self.ambulances[i]);
        let Some(amb) = amb else {
            return Some(eta_seconds(r.loc, h.loc()));
        };
        if amb.state == AmbState::ToHospital {
            return Some(eta_seconds(amb.pos, h.loc()));
        }
        Some(self.eta_to_patient(r).unwrap_or(0.0) + eta_seconds(r.loc, h.loc()))
    }

    /// Hospitals ranked best first for this request, from the current bed counts.
    pub fn matches(&self, request_id: &str) -> Result<Vec<HospitalMatch>, ApiError> {
        let i = self
            .request_idx(request_id)
            .ok_or_else(|| not_found_request(request_id))?;
        let r = &self.requests[i];
        Ok(rank_hospitals(&self.hospitals, r.condition, r.loc))
    }

    // ------------------------------------------------------------------ tracking

    fn touch_amb(&mut self, i: usize) {
        self.touched_amb.insert(i);
    }

    fn touch_req(&mut self, i: usize) {
        self.touched_req.insert(i);
    }

    fn touch_hosp(&mut self, i: usize) {
        self.touched_hosp.insert(i);
    }

    /// Drains everything touched since the last call.
    pub fn take_changes(&mut self) -> Changes {
        let amb = mem::take(&mut self.touched_amb);
        let req = mem::take(&mut self.touched_req);
        let eta = mem::take(&mut self.eta_req);
        let hosp = mem::take(&mut self.touched_hosp);
        let sim = mem::take(&mut self.sim_touched);

        let broadcast: BTreeSet<usize> = req.union(&eta).copied().collect();
        Changes {
            ambulances: amb.iter().map(|&i| self.ambulances[i].view()).collect(),
            requests: broadcast
                .iter()
                .map(|&i| self.request_view(&self.requests[i]))
                .collect(),
            persist_requests: req.iter().map(|&i| self.requests[i].clone()).collect(),
            hospitals: hosp.iter().map(|&i| self.hospitals[i].clone()).collect(),
            sim: sim.then_some(self.speed),
        }
    }

    // ------------------------------------------------------------------ actions

    pub fn set_speed(&mut self, speed: u32) -> Result<u32, ApiError> {
        if !SPEEDS.contains(&speed) {
            return Err(ApiError::bad_request("speed must be 1, 5 or 20"));
        }
        if speed != self.speed {
            self.speed = speed;
            self.sim_touched = true;
        }
        Ok(self.speed)
    }

    /// Step 1: the citizen reports an emergency.
    pub fn create_request(&mut self, input: NewRequest) -> Result<RequestView, ApiError> {
        if !input.lat.is_finite() || !(-90.0..=90.0).contains(&input.lat) {
            return Err(ApiError::bad_request("lat must be between -90 and 90"));
        }
        if !input.lng.is_finite() || !(-180.0..=180.0).contains(&input.lng) {
            return Err(ApiError::bad_request("lng must be between -180 and 180"));
        }
        if let Some(age) = input.age {
            if !(0..=130).contains(&age) {
                return Err(ApiError::bad_request("age must be between 0 and 130"));
            }
        }
        let name = input.patient_name.unwrap_or_default();
        let name = name.trim();
        let seq = self.next_seq;
        self.next_seq += 1;
        let now = now_iso();
        let mut timeline = Timeline::default();
        timeline.set(Status::Requested, now.clone());
        let r = Req {
            id: format!("NX-{seq}"),
            seq,
            patient_name: if name.is_empty() {
                "Unknown patient".to_string()
            } else {
                name.to_string()
            },
            age: input.age,
            condition: input.condition,
            severity: input.severity,
            notes: input.notes.unwrap_or_default().trim().to_string(),
            loc: LatLng::new(input.lat, input.lng),
            status: Status::Requested,
            hospital_id: None,
            ambulance_id: None,
            waiting_for_unit: false,
            scene_dwell: 0.0,
            created_at: now,
            timeline,
            vitals: Vec::new(),
        };
        let view = self.request_view(&r);
        self.requests.push(r);
        self.touch_req(self.requests.len() - 1);
        Ok(view)
    }

    /// Steps 2-3: the hospital is chosen, a bed is reserved and the nearest
    /// available ambulance is assigned (or the request is queued).
    pub fn dispatch(
        &mut self,
        request_id: &str,
        hospital_id: &str,
    ) -> Result<RequestView, ApiError> {
        let ri = self
            .request_idx(request_id)
            .ok_or_else(|| not_found_request(request_id))?;
        if self.requests[ri].hospital_id.is_some() {
            return Err(ApiError::conflict(format!(
                "request {request_id} is already dispatched"
            )));
        }
        let hi = self
            .hospital_idx(hospital_id)
            .ok_or_else(|| ApiError::not_found(format!("hospital {hospital_id} not found")))?;

        self.requests[ri].hospital_id = Some(hospital_id.to_string());
        self.hospitals[hi].free_beds = (self.hospitals[hi].free_beds - 1).max(0);
        self.touch_hosp(hi);
        self.touch_req(ri);
        self.assign(ri);
        Ok(self.request_view(&self.requests[ri]))
    }

    /// Crew confirms the patient is on board.
    pub fn pickup(&mut self, request_id: &str) -> Result<RequestView, ApiError> {
        let ri = self
            .request_idx(request_id)
            .ok_or_else(|| not_found_request(request_id))?;
        self.confirm_pickup(ri)?;
        Ok(self.request_view(&self.requests[ri]))
    }

    fn confirm_pickup(&mut self, ri: usize) -> Result<(), ApiError> {
        let unit = self.requests[ri]
            .ambulance_id
            .as_deref()
            .and_then(|id| self.ambulance_idx(id));
        // The unit must be at the patient AND still on this request. A handed-over request keeps
        // its `ambulance_id`, and that unit may by now be at another patient.
        let req_id = self.requests[ri].id.as_str();
        let Some(ai) = unit.filter(|&ai| {
            self.ambulances[ai].state == AmbState::AtScene
                && self.ambulances[ai].request_id.as_deref() == Some(req_id)
        }) else {
            return Err(ApiError::conflict(
                "pickup needs the ambulance to be at the patient",
            ));
        };
        self.ambulances[ai].state = AmbState::ToHospital;
        self.requests[ri].status = Status::EnRoute;
        self.requests[ri].timeline.set(Status::EnRoute, now_iso());
        self.touch_amb(ai);
        self.touch_req(ri);
        Ok(())
    }

    /// Step 4: crew adds vitals; the hospital sees them on the same brief.
    pub fn add_vitals(
        &mut self,
        request_id: &str,
        v: VitalsInput,
    ) -> Result<RequestView, ApiError> {
        let ri = self
            .request_idx(request_id)
            .ok_or_else(|| not_found_request(request_id))?;
        let check = |name: &str, value: Option<i64>, max: i64| match value {
            Some(x) if !(0..=max).contains(&x) => Err(ApiError::bad_request(format!(
                "{name} must be between 0 and {max}"
            ))),
            _ => Ok(()),
        };
        check("heart_rate", v.heart_rate, 300)?;
        check("systolic", v.systolic, 300)?;
        check("diastolic", v.diastolic, 200)?;
        check("spo2", v.spo2, 100)?;
        self.requests[ri].vitals.push(Vitals {
            heart_rate: v.heart_rate,
            systolic: v.systolic,
            diastolic: v.diastolic,
            spo2: v.spo2,
            note: v.note.unwrap_or_default().trim().to_string(),
            at: now_iso(),
        });
        self.touch_req(ri);
        Ok(self.request_view(&self.requests[ri]))
    }

    /// Step 5: the hospital takes the patient. Frees the ambulance.
    pub fn handover(&mut self, request_id: &str) -> Result<RequestView, ApiError> {
        let ri = self
            .request_idx(request_id)
            .ok_or_else(|| not_found_request(request_id))?;
        if self.requests[ri].status != Status::Arrived {
            return Err(ApiError::conflict(
                "handover needs the request to be in status arrived",
            ));
        }
        self.requests[ri].status = Status::HandedOver;
        self.requests[ri]
            .timeline
            .set(Status::HandedOver, now_iso());
        self.touch_req(ri);
        let unit = self.requests[ri]
            .ambulance_id
            .as_deref()
            .and_then(|id| self.ambulance_idx(id));
        if let Some(ai) = unit {
            let u = &mut self.ambulances[ai];
            u.state = AmbState::Available;
            u.request_id = None;
            u.wander = None;
            self.touch_amb(ai);
        }
        Ok(self.request_view(&self.requests[ri]))
    }

    /// Changes a hospital's free beds, clamped to `0..=capacity`.
    pub fn adjust_beds(&mut self, hospital_id: &str, delta: i64) -> Result<Hospital, ApiError> {
        let hi = self
            .hospital_idx(hospital_id)
            .ok_or_else(|| ApiError::not_found(format!("hospital {hospital_id} not found")))?;
        let h = &mut self.hospitals[hi];
        h.free_beds = h.free_beds.saturating_add(delta).clamp(0, h.capacity);
        self.touch_hosp(hi);
        Ok(self.hospitals[hi].clone())
    }

    // --------------------------------------------------------------- simulation

    /// Advances the world by `dt` simulated seconds.
    pub fn tick(&mut self, dt: f64) {
        self.move_fleet(dt);
        self.drift_beds(dt);
        self.assign_queued();
        for (i, r) in self.requests.iter().enumerate() {
            if matches!(r.status, Status::Dispatched | Status::EnRoute) {
                self.eta_req.insert(i);
            }
        }
    }

    /// Assigns the nearest available unit to the request, or queues it.
    fn assign(&mut self, ri: usize) {
        let loc = self.requests[ri].loc;
        let mut best: Option<(usize, f64)> = None;
        for (i, a) in self.ambulances.iter().enumerate() {
            if a.state != AmbState::Available {
                continue;
            }
            let d = meters(a.pos, loc);
            if best.is_none_or(|(_, bd)| d < bd) {
                best = Some((i, d));
            }
        }
        match best {
            None => {
                if !self.requests[ri].waiting_for_unit {
                    self.requests[ri].waiting_for_unit = true;
                    self.touch_req(ri);
                }
            }
            Some((ai, _)) => {
                let req_id = self.requests[ri].id.clone();
                let unit = &mut self.ambulances[ai];
                unit.state = AmbState::ToScene;
                unit.request_id = Some(req_id);
                unit.wander = None;
                let unit_id = unit.id.clone();
                let r = &mut self.requests[ri];
                r.ambulance_id = Some(unit_id);
                r.waiting_for_unit = false;
                r.status = Status::Dispatched;
                r.timeline.set(Status::Dispatched, now_iso());
                self.touch_amb(ai);
                self.touch_req(ri);
            }
        }
    }

    /// Retries queued requests: critical before serious before stable, then oldest first.
    fn assign_queued(&mut self) {
        let mut waiting: Vec<usize> = self
            .requests
            .iter()
            .enumerate()
            .filter(|(_, r)| r.waiting_for_unit && r.hospital_id.is_some())
            .map(|(i, _)| i)
            .collect();
        waiting.sort_by_key(|&i| (self.requests[i].severity.rank(), self.requests[i].seq));
        for ri in waiting {
            self.assign(ri);
        }
    }

    fn move_fleet(&mut self, dt: f64) {
        for ai in 0..self.ambulances.len() {
            match self.ambulances[ai].state {
                AmbState::Available => self.patrol(ai, dt),
                AmbState::Busy => {
                    let u = &mut self.ambulances[ai];
                    u.busy_remaining -= dt;
                    if u.busy_remaining <= 0.0 {
                        u.state = AmbState::Available;
                        self.touch_amb(ai);
                    }
                }
                AmbState::ToScene => {
                    let Some(ri) = self.request_of(ai) else {
                        self.release(ai);
                        continue;
                    };
                    let target = self.requests[ri].loc;
                    if step_toward(&mut self.ambulances[ai].pos, target, dt, 1.0) {
                        self.ambulances[ai].state = AmbState::AtScene;
                        self.requests[ri].scene_dwell = 0.0;
                    }
                    self.touch_amb(ai);
                }
                AmbState::AtScene => {
                    let Some(ri) = self.request_of(ai) else {
                        self.release(ai);
                        continue;
                    };
                    self.requests[ri].scene_dwell += dt;
                    if self.requests[ri].scene_dwell >= AUTO_PICKUP_AFTER_S {
                        let _ = self.confirm_pickup(ri);
                    }
                }
                AmbState::ToHospital => {
                    let Some(ri) = self.request_of(ai) else {
                        self.release(ai);
                        continue;
                    };
                    let Some(hi) = self.requests[ri]
                        .hospital_id
                        .as_deref()
                        .and_then(|id| self.hospital_idx(id))
                    else {
                        self.release(ai);
                        continue;
                    };
                    let target = self.hospitals[hi].loc();
                    if step_toward(&mut self.ambulances[ai].pos, target, dt, 1.0) {
                        self.ambulances[ai].state = AmbState::AtHospital;
                        self.requests[ri].status = Status::Arrived;
                        self.requests[ri].timeline.set(Status::Arrived, now_iso());
                        self.touch_req(ri);
                    }
                    self.touch_amb(ai);
                }
                AmbState::AtHospital => {} // waits for the hospital to confirm the handover
            }
        }
    }

    fn request_of(&self, ai: usize) -> Option<usize> {
        self.request_idx(self.ambulances[ai].request_id.as_deref()?)
    }

    /// A unit whose request vanished goes back to the pool.
    fn release(&mut self, ai: usize) {
        self.ambulances[ai].state = AmbState::Available;
        self.touch_amb(ai);
    }

    /// Idle units roam so the fleet looks alive, and occasionally take other calls.
    fn patrol(&mut self, ai: usize, dt: f64) {
        if self.rng.gen_range(0.0..1.0) < dt / 900.0 {
            let busy_for = 90.0 + self.rng.gen_range(0..180) as f64;
            let u = &mut self.ambulances[ai];
            u.state = AmbState::Busy;
            u.busy_remaining = busy_for;
            self.touch_amb(ai);
            return;
        }
        if self.ambulances[ai].wander.is_none() {
            let p = seed::random_delhi_point(&mut self.rng);
            self.ambulances[ai].wander = Some(p);
        }
        let u = &mut self.ambulances[ai];
        let target = u.wander.expect("set above");
        if step_toward(&mut u.pos, target, dt, 0.5) {
            u.wander = None;
        }
        self.touch_amb(ai);
    }

    /// Every 25 simulated seconds one random hospital gains or loses a bed.
    fn drift_beds(&mut self, dt: f64) {
        self.bed_clock += dt;
        if self.bed_clock < BED_DRIFT_EVERY_S {
            return;
        }
        self.bed_clock = 0.0;
        let hi = self.rng.gen_range(0..self.hospitals.len());
        let delta = if self.rng.gen_bool(0.5) { 1 } else { -1 };
        let h = &mut self.hospitals[hi];
        let before = h.free_beds;
        h.free_beds = (h.free_beds + delta).clamp(0, h.capacity);
        if h.free_beds != before {
            self.touch_hosp(hi);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::geo::DEMO_PATIENT;

    fn world() -> World {
        World::seeded(7)
    }

    fn new_request(w: &mut World, severity: Severity, condition: Condition) -> String {
        w.create_request(NewRequest {
            patient_name: Some("Asha".into()),
            age: Some(52),
            condition,
            severity,
            notes: Some("Chest pain".into()),
            lat: DEMO_PATIENT.lat,
            lng: DEMO_PATIENT.lng,
        })
        .unwrap()
        .id
    }

    fn best_hospital(w: &World, id: &str) -> String {
        w.matches(id).unwrap()[0].hospital_id.clone()
    }

    /// Makes every unit busy "forever" so nothing is available.
    fn block_fleet(w: &mut World) {
        for u in &mut w.ambulances {
            u.state = AmbState::Busy;
            u.busy_remaining = 1e9;
        }
    }

    fn run_until(w: &mut World, dt: f64, mut done: impl FnMut(&World) -> bool) {
        for _ in 0..2000 {
            if done(w) {
                return;
            }
            w.tick(dt);
        }
        panic!("simulation did not reach the expected state");
    }

    fn status(w: &World, id: &str) -> Status {
        w.request(id).unwrap().status
    }

    #[test]
    fn a_new_request_starts_as_requested_with_no_hospital_or_unit() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        let r = w.request(&id).unwrap();
        assert_eq!(r.status, Status::Requested);
        assert!(r.hospital_id.is_none() && r.ambulance_id.is_none());
        assert!(r.eta_to_patient_s.is_none() && r.eta_to_hospital_s.is_none());
        assert_eq!(id, "NX-1001");
        assert_eq!(
            new_request(&mut w, Severity::Stable, Condition::Other),
            "NX-1002"
        );
    }

    #[test]
    fn blank_patient_name_becomes_unknown_patient() {
        let mut w = world();
        let r = w
            .create_request(NewRequest {
                patient_name: Some("   ".into()),
                age: None,
                condition: Condition::Other,
                severity: Severity::Stable,
                notes: None,
                lat: DEMO_PATIENT.lat,
                lng: DEMO_PATIENT.lng,
            })
            .unwrap();
        assert_eq!(r.patient_name, "Unknown patient");
        assert_eq!(r.notes, "");
    }

    #[test]
    fn create_rejects_out_of_range_input() {
        let mut w = world();
        let mut input = NewRequest {
            patient_name: None,
            age: Some(200),
            condition: Condition::Other,
            severity: Severity::Stable,
            notes: None,
            lat: 28.6,
            lng: 77.2,
        };
        assert_eq!(
            w.create_request(input.clone()).unwrap_err().code,
            "bad_request"
        );
        input.age = None;
        input.lat = 95.0;
        assert_eq!(w.create_request(input).unwrap_err().code, "bad_request");
        assert!(w.requests.is_empty());
    }

    #[test]
    fn dispatch_assigns_the_nearest_available_ambulance_and_reserves_a_bed() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        let hid = best_hospital(&w, &id);
        let beds_before = w.hospital(&hid).unwrap().free_beds;
        let nearest = w
            .ambulances
            .iter()
            .filter(|a| a.state == AmbState::Available)
            .min_by(|a, b| meters(a.pos, DEMO_PATIENT).total_cmp(&meters(b.pos, DEMO_PATIENT)))
            .unwrap()
            .id
            .clone();

        let r = w.dispatch(&id, &hid).unwrap();

        assert_eq!(r.status, Status::Dispatched);
        assert_eq!(r.hospital_id.as_deref(), Some(hid.as_str()));
        assert_eq!(r.ambulance_id.as_deref(), Some(nearest.as_str()));
        assert!(!r.waiting_for_unit);
        assert!(r.timeline.dispatched.is_some());
        let unit = &w.ambulances[w.ambulance_idx(&nearest).unwrap()];
        assert_eq!(unit.state, AmbState::ToScene);
        assert_eq!(unit.request_id.as_deref(), Some(id.as_str()));
        assert_eq!(w.hospital(&hid).unwrap().free_beds, beds_before - 1);
        assert!(r.eta_to_patient_s.unwrap() > 0.0);
        assert!(r.eta_to_hospital_s.unwrap() > r.eta_to_patient_s.unwrap());
    }

    #[test]
    fn dispatching_twice_is_a_conflict() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        let hid = best_hospital(&w, &id);
        w.dispatch(&id, &hid).unwrap();
        let beds = w.hospital(&hid).unwrap().free_beds;
        let err = w.dispatch(&id, &hid).unwrap_err();
        assert_eq!(err.code, "conflict");
        assert_eq!(w.hospital(&hid).unwrap().free_beds, beds);
    }

    #[test]
    fn dispatch_to_an_unknown_hospital_is_not_found_and_leaves_the_request_alone() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        assert_eq!(w.dispatch(&id, "nope").unwrap_err().code, "not_found");
        assert!(w.request(&id).unwrap().hospital_id.is_none());
    }

    #[test]
    fn with_no_free_ambulance_the_request_queues_then_gets_a_unit_when_one_frees_up() {
        let mut w = world();
        block_fleet(&mut w);
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        w.dispatch(&id, "aiims").unwrap();

        let r = w.request(&id).unwrap();
        assert_eq!(r.status, Status::Requested);
        assert!(r.waiting_for_unit);
        assert!(r.ambulance_id.is_none());

        w.ambulances[0].state = AmbState::Available;
        w.tick(0.01);

        let r = w.request(&id).unwrap();
        assert!(!r.waiting_for_unit);
        assert_eq!(r.status, Status::Dispatched);
        assert_eq!(r.ambulance_id.as_deref(), Some("amb01"));
    }

    #[test]
    fn queued_critical_requests_are_served_before_serious_before_stable() {
        let mut w = world();
        block_fleet(&mut w);
        let stable = new_request(&mut w, Severity::Stable, Condition::Other);
        w.dispatch(&stable, "aiims").unwrap();
        let serious = new_request(&mut w, Severity::Serious, Condition::Other);
        w.dispatch(&serious, "aiims").unwrap();
        let critical = new_request(&mut w, Severity::Critical, Condition::Other);
        w.dispatch(&critical, "aiims").unwrap();

        w.ambulances[0].state = AmbState::Available;
        w.tick(0.01);
        assert_eq!(status(&w, &critical), Status::Dispatched);
        assert!(w.request(&serious).unwrap().waiting_for_unit);
        assert!(w.request(&stable).unwrap().waiting_for_unit);

        w.ambulances[1].state = AmbState::Available;
        w.tick(0.01);
        assert_eq!(status(&w, &serious), Status::Dispatched);
        assert!(w.request(&stable).unwrap().waiting_for_unit);
    }

    #[test]
    fn equal_severity_is_served_oldest_first() {
        let mut w = world();
        block_fleet(&mut w);
        let first = new_request(&mut w, Severity::Serious, Condition::Other);
        let second = new_request(&mut w, Severity::Serious, Condition::Other);
        // Dispatch the newer one first: queue order must still follow request age.
        w.dispatch(&second, "aiims").unwrap();
        w.dispatch(&first, "aiims").unwrap();
        w.ambulances[0].state = AmbState::Available;
        w.tick(0.01);
        assert_eq!(status(&w, &first), Status::Dispatched);
        assert!(w.request(&second).unwrap().waiting_for_unit);
    }

    #[test]
    fn the_ambulance_drives_requested_dispatched_en_route_arrived_in_order() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        let hid = best_hospital(&w, &id);
        w.dispatch(&id, &hid).unwrap();

        let mut seen = vec![status(&w, &id)];
        run_until(&mut w, 5.0, |w| {
            let s = status(w, &id);
            if *seen.last().unwrap() != s {
                seen.push(s);
            }
            s == Status::Arrived
        });

        assert_eq!(seen, [Status::Dispatched, Status::EnRoute, Status::Arrived]);
        let r = w.request(&id).unwrap();
        for s in [
            Status::Requested,
            Status::Dispatched,
            Status::EnRoute,
            Status::Arrived,
        ] {
            assert!(r.timeline.get(s).is_some(), "{s:?} should be timestamped");
        }
        let unit = &w.ambulances[w.ambulance_idx(r.ambulance_id.as_deref().unwrap()).unwrap()];
        assert_eq!(unit.state, AmbState::AtHospital);
        let h = &w.hospitals[w.hospital_idx(&hid).unwrap()];
        assert_eq!(unit.pos, h.loc());
        assert_eq!(r.eta_to_hospital_s, Some(0.0));
    }

    #[test]
    fn pickup_happens_on_its_own_after_15_simulated_seconds_at_the_patient() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        w.dispatch(&id, "aiims").unwrap();
        let ai = w
            .ambulance_idx(w.request(&id).unwrap().ambulance_id.as_deref().unwrap())
            .unwrap();
        run_until(&mut w, 2.0, |w| w.ambulances[ai].state == AmbState::AtScene);
        w.tick(14.0);
        assert_eq!(status(&w, &id), Status::Dispatched);
        w.tick(2.0);
        assert_eq!(status(&w, &id), Status::EnRoute);
    }

    #[test]
    fn handover_needs_arrival_then_frees_the_ambulance() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        let hid = best_hospital(&w, &id);
        w.dispatch(&id, &hid).unwrap();

        assert_eq!(w.handover(&id).unwrap_err().code, "conflict");
        assert_eq!(status(&w, &id), Status::Dispatched);

        run_until(&mut w, 5.0, |w| status(w, &id) == Status::Arrived);
        let amb_id = w.request(&id).unwrap().ambulance_id.unwrap();
        let r = w.handover(&id).unwrap();

        assert_eq!(r.status, Status::HandedOver);
        assert!(r.timeline.handed_over.is_some());
        let unit = &w.ambulances[w.ambulance_idx(&amb_id).unwrap()];
        assert_eq!(unit.state, AmbState::Available);
        assert!(unit.request_id.is_none());
        assert_eq!(w.handover(&id).unwrap_err().code, "conflict");
    }

    #[test]
    fn the_crew_can_confirm_pickup_early_but_only_once_at_the_patient() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        let hid = best_hospital(&w, &id);
        w.dispatch(&id, &hid).unwrap();

        assert_eq!(w.pickup(&id).unwrap_err().code, "conflict"); // still driving
        assert_eq!(status(&w, &id), Status::Dispatched);

        let ai = w
            .ambulance_idx(w.request(&id).unwrap().ambulance_id.as_deref().unwrap())
            .unwrap();
        run_until(&mut w, 2.0, |w| w.ambulances[ai].state == AmbState::AtScene);
        assert_eq!(w.pickup(&id).unwrap().status, Status::EnRoute);
        assert_eq!(w.pickup(&id).unwrap_err().code, "conflict");
    }

    #[test]
    fn a_stale_pickup_on_a_handed_over_request_changes_nothing() {
        let mut w = world();
        let a = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        let hid = best_hospital(&w, &a);
        w.dispatch(&a, &hid).unwrap();
        run_until(&mut w, 2.0, |w| status(w, &a) == Status::EnRoute);
        run_until(&mut w, 2.0, |w| status(w, &a) == Status::Arrived);
        let unit_id = w.request(&a).unwrap().ambulance_id.unwrap();
        let ai = w.ambulance_idx(&unit_id).unwrap();
        w.handover(&a).unwrap();

        // The freed unit is sent to a new patient standing right where it is, and gets there.
        let pos = w.ambulances[ai].pos;
        let b = w
            .create_request(NewRequest {
                patient_name: Some("B".into()),
                age: None,
                condition: Condition::Other,
                severity: Severity::Critical,
                notes: None,
                lat: pos.lat,
                lng: pos.lng,
            })
            .unwrap()
            .id;
        w.dispatch(&b, &hid).unwrap();
        assert_eq!(
            w.request(&b).unwrap().ambulance_id.as_deref(),
            Some(unit_id.as_str())
        );
        run_until(&mut w, 0.5, |w| w.ambulances[ai].state == AmbState::AtScene);

        // A late pickup for A must be refused and must not touch A, B or the unit.
        assert_eq!(w.pickup(&a).unwrap_err().code, "conflict");
        assert_eq!(status(&w, &a), Status::HandedOver);
        assert_eq!(status(&w, &b), Status::Dispatched);
        assert_eq!(w.ambulances[ai].state, AmbState::AtScene);
    }

    #[test]
    fn pickup_before_dispatch_is_a_conflict() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        assert_eq!(w.pickup(&id).unwrap_err().code, "conflict");
    }

    #[test]
    fn eta_to_the_patient_shrinks_as_the_ambulance_drives() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        let hid = best_hospital(&w, &id);
        w.dispatch(&id, &hid).unwrap();
        let before = w.request(&id).unwrap().eta_to_patient_s.unwrap();
        w.tick(5.0);
        let after = w.request(&id).unwrap();
        assert!(after.eta_to_patient_s.unwrap() < before);
        // Total ETA to the hospital includes the leg to the patient.
        assert!(after.eta_to_hospital_s.unwrap() > after.eta_to_patient_s.unwrap());
    }

    #[test]
    fn vitals_added_by_the_crew_appear_on_the_shared_request() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        let r = w
            .add_vitals(
                &id,
                VitalsInput {
                    heart_rate: Some(110),
                    systolic: Some(90),
                    diastolic: Some(60),
                    spo2: Some(94),
                    note: Some("Sweating".into()),
                },
            )
            .unwrap();
        assert_eq!(r.vitals.len(), 1);
        assert_eq!(r.vitals[0].heart_rate, Some(110));
        assert_eq!(r.vitals[0].note, "Sweating");
        let bad = VitalsInput {
            spo2: Some(101),
            ..Default::default()
        };
        assert_eq!(w.add_vitals(&id, bad).unwrap_err().code, "bad_request");
        assert_eq!(w.request(&id).unwrap().vitals.len(), 1);
    }

    #[test]
    fn bed_adjustments_stay_between_zero_and_capacity() {
        let mut w = world();
        assert_eq!(w.adjust_beds("aiims", -1000).unwrap().free_beds, 0);
        assert_eq!(w.adjust_beds("aiims", 1000).unwrap().free_beds, 40);
        assert_eq!(w.adjust_beds("aiims", i64::MAX).unwrap().free_beds, 40);
        assert_eq!(w.adjust_beds("nope", 1).unwrap_err().code, "not_found");
    }

    #[test]
    fn dispatch_never_takes_beds_below_zero() {
        let mut w = world();
        w.adjust_beds("aiims", -1000).unwrap();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        w.dispatch(&id, "aiims").unwrap();
        assert_eq!(w.hospital("aiims").unwrap().free_beds, 0);
    }

    #[test]
    fn speed_accepts_only_1_5_and_20() {
        let mut w = world();
        assert_eq!(w.speed, 5);
        assert_eq!(w.set_speed(20).unwrap(), 20);
        assert_eq!(w.set_speed(3).unwrap_err().code, "bad_request");
        assert_eq!(w.speed, 20);
    }

    #[test]
    fn bed_drift_moves_one_hospital_by_one_every_25_simulated_seconds() {
        let mut w = world();
        let before: Vec<i64> = w.hospitals.iter().map(|h| h.free_beds).collect();
        w.tick(24.0);
        let mid: Vec<i64> = w.hospitals.iter().map(|h| h.free_beds).collect();
        assert_eq!(before, mid);
        w.tick(1.0);
        let after: Vec<i64> = w.hospitals.iter().map(|h| h.free_beds).collect();
        let diff: Vec<i64> = before
            .iter()
            .zip(&after)
            .map(|(a, b)| (b - a).abs())
            .collect();
        assert_eq!(diff.iter().sum::<i64>(), 1);
    }

    #[test]
    fn busy_units_come_back_after_their_time() {
        let mut w = world();
        let ai = w
            .ambulances
            .iter()
            .position(|a| a.state == AmbState::Busy)
            .unwrap();
        w.ambulances[ai].busy_remaining = 10.0;
        w.tick(9.0);
        assert_eq!(w.ambulances[ai].state, AmbState::Busy);
        w.tick(2.0);
        assert_eq!(w.ambulances[ai].state, AmbState::Available);
    }

    #[test]
    fn idle_units_patrol_at_half_speed() {
        let mut w = world();
        let ai = w
            .ambulances
            .iter()
            .position(|a| a.state == AmbState::Available)
            .unwrap();
        let start = w.ambulances[ai].pos;
        w.ambulances[ai].wander = Some(LatLng::new(start.lat + 0.1, start.lng));
        w.tick(10.0);
        let moved = meters(start, w.ambulances[ai].pos);
        // 10 s * (30/3.6)/1.4 * 0.5 = 29.76 m
        assert!((moved - 29.76).abs() < 0.5, "{moved}");
    }

    #[test]
    fn changes_report_only_what_moved_and_refresh_open_etas() {
        let mut w = world();
        let id = new_request(&mut w, Severity::Critical, Condition::Cardiac);
        let first = w.take_changes();
        assert_eq!(first.requests.len(), 1);
        assert_eq!(first.persist_requests.len(), 1);
        assert!(w.take_changes().is_empty());

        w.dispatch(&id, "aiims").unwrap();
        w.take_changes();
        w.tick(1.0);
        let c = w.take_changes();
        // The ETA refresh is broadcast but needs no database write.
        assert!(c.requests.iter().any(|r| r.id == id));
        assert!(c.persist_requests.is_empty());
        assert!(!c.ambulances.is_empty());
        let kinds: Vec<String> = c
            .messages()
            .iter()
            .map(|m| {
                serde_json::from_str::<Value>(m).unwrap()["type"]
                    .as_str()
                    .unwrap()
                    .to_string()
            })
            .collect();
        assert!(kinds.contains(&"ambulances".to_string()));
        assert!(kinds.contains(&"request".to_string()));
    }

    #[test]
    fn the_snapshot_has_everything() {
        let mut w = world();
        new_request(&mut w, Severity::Stable, Condition::Other);
        let s = w.snapshot();
        assert_eq!(s["type"], "snapshot");
        assert_eq!(s["hospitals"].as_array().unwrap().len(), 11);
        assert_eq!(s["ambulances"].as_array().unwrap().len(), 15);
        assert_eq!(s["requests"].as_array().unwrap().len(), 1);
        assert_eq!(s["sim"]["speed"], 5);
    }

    #[test]
    fn the_same_seed_gives_the_same_world() {
        let a = World::seeded(3);
        let b = World::seeded(3);
        let beds = |w: &World| w.hospitals.iter().map(|h| h.free_beds).collect::<Vec<_>>();
        assert_eq!(beds(&a), beds(&b));
        assert_eq!(a.ambulances[0].pos, b.ambulances[0].pos);
    }
}
