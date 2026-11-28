//! Writes `shared/test-vectors/{geo,matching}.json` from this implementation.
//!
//! Run from `server/`: `cargo run --example gen_vectors`. The Dart app loads the
//! same files in its tests, so the two implementations cannot drift apart. The
//! `tests/vectors.rs` test fails if the committed files stop matching the code.

use std::fs;
use std::path::PathBuf;

use nexus_server::geo::{eta_seconds, meters, LatLng};
use nexus_server::matching::rank_hospitals;
use nexus_server::models::{Condition, Hospital, Severity};
use nexus_server::seed::seed_hospitals;
use rand::rngs::StdRng;
use rand::SeedableRng;
use serde_json::{json, Value};

/// Free beds are fixed here (not random) so the vectors are reproducible. They
/// cover zero beds, fewer than 8 and 8 or more.
const FREE_BEDS: [(&str, i64); 11] = [
    ("aiims", 17),
    ("safdarjung", 4),
    ("gangaram", 9),
    ("lnjp", 0),
    ("rml", 12),
    ("maxsaket", 2),
    ("escorts", 8),
    ("apollo", 6),
    ("blk", 10),
    ("gtb", 3),
    ("medanta", 15),
];

fn hospitals() -> Vec<Hospital> {
    let mut hs = seed_hospitals(&mut StdRng::seed_from_u64(0));
    for h in &mut hs {
        h.free_beds = FREE_BEDS.iter().find(|(id, _)| *id == h.id).unwrap().1;
    }
    hs
}

fn matching_json() -> Value {
    let hs = hospitals();
    // (condition, severity, lat, lng)
    let mut requests: Vec<(Condition, Severity, f64, f64)> = Condition::ALL
        .iter()
        .map(|&c| (c, Severity::Critical, 28.6315, 77.2167))
        .collect();
    requests.extend([
        (Condition::Cardiac, Severity::Serious, 28.4595, 77.0266), // Gurugram
        (Condition::Burns, Severity::Critical, 28.6850, 77.3000),  // near GTB
        (Condition::Trauma, Severity::Stable, 28.5245, 77.2066),   // Saket
        (Condition::Maternity, Severity::Serious, 28.5500, 77.2500), // Okhla
        (Condition::Stroke, Severity::Critical, 28.6600, 77.1500), // west Delhi
        (Condition::Other, Severity::Stable, 28.7041, 77.1025),    // far north-west
    ]);
    let cases: Vec<Value> = requests
        .into_iter()
        .map(|(condition, severity, lat, lng)| {
            let expected: Vec<Value> = rank_hospitals(&hs, condition, LatLng::new(lat, lng))
                .into_iter()
                .map(|m| {
                    json!({
                        "hospital_id": m.hospital_id,
                        "score": m.score,
                        "suitable": m.suitable,
                        "eta_seconds": m.eta_seconds,
                    })
                })
                .collect();
            json!({
                "request": { "condition": condition, "severity": severity, "lat": lat, "lng": lng },
                "expected": expected,
            })
        })
        .collect();
    json!({ "hospitals": hs, "cases": cases })
}

fn geo_json() -> Value {
    let hs = hospitals();
    let cp = (28.6315, 77.2167);
    let mut pairs: Vec<((f64, f64), (f64, f64))> = vec![
        (cp, cp),
        (cp, (28.5672, 77.2100)), // Connaught Place -> AIIMS, about 7.2 km
        ((0.0, 0.0), (1.0, 0.0)), // one degree of latitude, 111194.93 m
        ((0.0, 0.0), (0.0, 1.0)), // one degree of longitude on the equator
        ((28.6139, 77.2090), (28.6139, 77.2091)), // about 10 m
        ((28.6139, 77.2090), (28.7041, 77.1025)),
        ((-33.8688, 151.2093), (51.5074, -0.1278)), // Sydney -> London
        ((90.0, 0.0), (-90.0, 0.0)),                // pole to pole
    ];
    for h in &hs {
        pairs.push((cp, (h.lat, h.lng)));
    }
    let cases: Vec<Value> = pairs
        .into_iter()
        .map(|(from, to)| {
            let (a, b) = (LatLng::new(from.0, from.1), LatLng::new(to.0, to.1));
            json!({
                "from": [from.0, from.1],
                "to": [to.0, to.1],
                "meters": meters(a, b),
                "eta_seconds": eta_seconds(a, b),
            })
        })
        .collect();
    json!({ "cases": cases })
}

fn main() {
    let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../shared/test-vectors");
    fs::create_dir_all(&dir).expect("create shared/test-vectors");
    for (name, value) in [("geo.json", geo_json()), ("matching.json", matching_json())] {
        let path = dir.join(name);
        let text = serde_json::to_string_pretty(&value).unwrap() + "\n";
        fs::write(&path, text).expect("write vector file");
        println!("wrote {}", path.display());
    }
}
