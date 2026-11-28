//! Checks the committed `shared/test-vectors/*.json` against this implementation.
//!
//! The Dart app runs the same files, so a failure here means the server and the
//! contract (or the app) have drifted. Regenerate with `cargo run --example
//! gen_vectors` only when the rules in `docs/API.md` change on purpose.

use std::fs;
use std::path::PathBuf;

use nexus_server::geo::{eta_seconds, meters, LatLng};
use nexus_server::matching::rank_hospitals;
use nexus_server::models::{Condition, Hospital};
use serde_json::Value;

fn load(name: &str) -> Value {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../shared/test-vectors")
        .join(name);
    let text = fs::read_to_string(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
    serde_json::from_str(&text).unwrap()
}

fn point(v: &Value) -> LatLng {
    LatLng::new(v[0].as_f64().unwrap(), v[1].as_f64().unwrap())
}

#[test]
fn geo_vectors_match() {
    let doc = load("geo.json");
    let cases = doc["cases"].as_array().unwrap();
    assert!(cases.len() >= 10);
    for c in cases {
        let (a, b) = (point(&c["from"]), point(&c["to"]));
        let want_m = c["meters"].as_f64().unwrap();
        let want_eta = c["eta_seconds"].as_f64().unwrap();
        assert!((meters(a, b) - want_m).abs() < 0.5, "{c}");
        // ETA tolerance follows from the 0.5 m distance tolerance.
        assert!(
            (eta_seconds(a, b) - want_eta).abs() < 0.5 * 1.4 / (30.0 / 3.6),
            "{c}"
        );
    }
}

#[test]
fn geo_vectors_agree_with_values_worked_out_by_hand() {
    let doc = load("geo.json");
    let find = |from: [f64; 2], to: [f64; 2]| -> f64 {
        doc["cases"]
            .as_array()
            .unwrap()
            .iter()
            .find(|c| c["from"] == serde_json::json!(from) && c["to"] == serde_json::json!(to))
            .unwrap()["meters"]
            .as_f64()
            .unwrap()
    };
    // One degree of latitude is 6371000 * pi / 180 metres.
    let degree = 6_371_000.0 * std::f64::consts::PI / 180.0;
    assert!((find([0.0, 0.0], [1.0, 0.0]) - degree).abs() < 0.01);
    assert!((find([0.0, 0.0], [0.0, 1.0]) - degree).abs() < 0.01);
    // Pole to pole is half the circumference.
    assert!((find([90.0, 0.0], [-90.0, 0.0]) - 6_371_000.0 * std::f64::consts::PI).abs() < 0.01);
    // Connaught Place to AIIMS is about 7.2 km in a straight line.
    let km = find([28.6315, 77.2167], [28.5672, 77.2100]) / 1000.0;
    assert!((7.1..7.3).contains(&km), "{km}");
    assert_eq!(find([28.6315, 77.2167], [28.6315, 77.2167]), 0.0);
}

#[test]
fn matching_vectors_match() {
    let doc = load("matching.json");
    let hospitals: Vec<Hospital> = serde_json::from_value(doc["hospitals"].clone()).unwrap();
    assert_eq!(hospitals.len(), 11);
    let cases = doc["cases"].as_array().unwrap();
    assert!(cases.len() >= 10);
    for case in cases {
        let req = &case["request"];
        let condition: Condition = serde_json::from_value(req["condition"].clone()).unwrap();
        let at = LatLng::new(req["lat"].as_f64().unwrap(), req["lng"].as_f64().unwrap());
        let got = rank_hospitals(&hospitals, condition, at);
        let want = case["expected"].as_array().unwrap();
        assert_eq!(got.len(), want.len());
        for (g, w) in got.iter().zip(want) {
            assert_eq!(g.hospital_id, w["hospital_id"].as_str().unwrap(), "{req}");
            assert_eq!(g.suitable, w["suitable"].as_bool().unwrap(), "{req}");
            assert!(
                (g.score - w["score"].as_f64().unwrap()).abs() < 1e-6,
                "{req}"
            );
            assert!(
                (g.eta_seconds - w["eta_seconds"].as_f64().unwrap()).abs() < 0.5,
                "{req}"
            );
        }
    }
}

#[test]
fn matching_vectors_cover_the_interesting_cases() {
    let doc = load("matching.json");
    let hospitals = doc["hospitals"].as_array().unwrap();
    let beds: Vec<i64> = hospitals
        .iter()
        .map(|h| h["free_beds"].as_i64().unwrap())
        .collect();
    assert!(beds.contains(&0), "needs a full hospital");
    assert!(
        beds.iter().any(|&b| (1..8).contains(&b)),
        "needs a partly full hospital"
    );
    assert!(beds.iter().any(|&b| b >= 8), "needs a roomy hospital");
    let cases = doc["cases"].as_array().unwrap();
    for c in Condition::ALL {
        assert!(
            cases
                .iter()
                .any(|case| case["request"]["condition"] == c.as_str()),
            "no case for {}",
            c.as_str()
        );
    }
    // At least one case ranks an unsuitable hospital below a suitable one.
    assert!(cases.iter().any(|case| {
        let e = case["expected"].as_array().unwrap();
        e.iter().any(|x| x["suitable"] == false) && e[0]["suitable"] == true
    }));
}
