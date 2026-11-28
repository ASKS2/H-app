//! Public data types and enums from `docs/API.md`.

use crate::geo::LatLng;
use serde::{Deserialize, Serialize};

macro_rules! str_enum {
    ($name:ident { $($var:ident => $s:literal),+ $(,)? }) => {
        #[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
        pub enum $name {
            $( #[serde(rename = $s)] $var ),+
        }

        impl $name {
            pub const ALL: &'static [$name] = &[$($name::$var),+];

            pub fn as_str(&self) -> &'static str {
                match self { $($name::$var => $s),+ }
            }

            pub fn parse(s: &str) -> Option<Self> {
                match s { $($s => Some($name::$var),)+ _ => None }
            }
        }
    };
}

str_enum!(Condition {
    Cardiac => "cardiac",
    Stroke => "stroke",
    Trauma => "trauma",
    Burns => "burns",
    Breathing => "breathing",
    Maternity => "maternity",
    Other => "other",
});

str_enum!(Severity {
    Critical => "critical",
    Serious => "serious",
    Stable => "stable",
});

str_enum!(Status {
    Requested => "requested",
    Dispatched => "dispatched",
    EnRoute => "en_route",
    Arrived => "arrived",
    HandedOver => "handed_over",
});

str_enum!(AmbState {
    Available => "available",
    ToScene => "to_scene",
    AtScene => "at_scene",
    ToHospital => "to_hospital",
    AtHospital => "at_hospital",
    Busy => "busy",
});

impl Severity {
    /// Queue priority: lower is served first (critical, serious, stable).
    pub fn rank(&self) -> u8 {
        match self {
            Severity::Critical => 0,
            Severity::Serious => 1,
            Severity::Stable => 2,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Hospital {
    pub id: String,
    pub name: String,
    pub area: String,
    pub lat: f64,
    pub lng: f64,
    pub specialties: Vec<Condition>,
    pub capacity: i64,
    pub free_beds: i64,
}

impl Hospital {
    pub fn loc(&self) -> LatLng {
        LatLng::new(self.lat, self.lng)
    }

    /// "Other" emergencies go to any hospital.
    pub fn supports(&self, c: Condition) -> bool {
        c == Condition::Other || self.specialties.contains(&c)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Ambulance {
    pub id: String,
    pub callsign: String,
    pub lat: f64,
    pub lng: f64,
    pub state: AmbState,
    pub request_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Vitals {
    pub heart_rate: Option<i64>,
    pub systolic: Option<i64>,
    pub diastolic: Option<i64>,
    pub spo2: Option<i64>,
    pub note: String,
    pub at: String,
}

/// Body of `POST /requests/{id}/vitals`.
#[derive(Debug, Clone, Default, Deserialize)]
pub struct VitalsInput {
    pub heart_rate: Option<i64>,
    pub systolic: Option<i64>,
    pub diastolic: Option<i64>,
    pub spo2: Option<i64>,
    pub note: Option<String>,
}

/// Body of `POST /requests`.
#[derive(Debug, Clone, Deserialize)]
pub struct NewRequest {
    pub patient_name: Option<String>,
    pub age: Option<i64>,
    pub condition: Condition,
    pub severity: Severity,
    pub notes: Option<String>,
    pub lat: f64,
    pub lng: f64,
}

/// Timestamps of each status the request has reached.
#[derive(Debug, Clone, Default, Serialize)]
pub struct Timeline {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub requested: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub dispatched: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub en_route: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub arrived: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub handed_over: Option<String>,
}

impl Timeline {
    pub fn set(&mut self, status: Status, at: String) {
        *self.slot(status) = Some(at);
    }

    pub fn get(&self, status: Status) -> Option<&str> {
        match status {
            Status::Requested => self.requested.as_deref(),
            Status::Dispatched => self.dispatched.as_deref(),
            Status::EnRoute => self.en_route.as_deref(),
            Status::Arrived => self.arrived.as_deref(),
            Status::HandedOver => self.handed_over.as_deref(),
        }
    }

    fn slot(&mut self, status: Status) -> &mut Option<String> {
        match status {
            Status::Requested => &mut self.requested,
            Status::Dispatched => &mut self.dispatched,
            Status::EnRoute => &mut self.en_route,
            Status::Arrived => &mut self.arrived,
            Status::HandedOver => &mut self.handed_over,
        }
    }
}

/// A request as the API returns it (with live ETAs).
#[derive(Debug, Clone, Serialize)]
pub struct RequestView {
    pub id: String,
    pub patient_name: String,
    pub age: Option<i64>,
    pub condition: Condition,
    pub severity: Severity,
    pub notes: String,
    pub lat: f64,
    pub lng: f64,
    pub status: Status,
    pub hospital_id: Option<String>,
    pub ambulance_id: Option<String>,
    pub waiting_for_unit: bool,
    pub created_at: String,
    pub timeline: Timeline,
    pub vitals: Vec<Vitals>,
    pub eta_to_patient_s: Option<f64>,
    pub eta_to_hospital_s: Option<f64>,
}

#[derive(Debug, Clone, Serialize)]
pub struct HospitalMatch {
    pub hospital_id: String,
    pub distance_km: f64,
    pub eta_seconds: f64,
    pub eta_score: f64,
    pub specialty_score: f64,
    pub bed_score: f64,
    pub score: f64,
    pub suitable: bool,
}
