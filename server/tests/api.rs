//! HTTP integration tests: the whole citizen flow through the public API.

use std::sync::Arc;
use std::time::Duration;

use axum::body::Body;
use axum::http::{Method, Request, StatusCode};
use axum::Router;
use futures_util::StreamExt;
use http_body_util::BodyExt;
use nexus_server::{router, AppState};
use serde_json::{json, Value};
use tower::ServiceExt;

const CP: (f64, f64) = (28.6315, 77.2167);

struct Api {
    app: Router,
    state: Arc<AppState>,
}

impl Api {
    fn new() -> Api {
        Api::with_state(Arc::new(AppState::in_memory(7)))
    }

    fn with_state(state: Arc<AppState>) -> Api {
        Api {
            app: router(state.clone()),
            state,
        }
    }

    async fn send(&self, method: Method, path: &str, body: Option<Value>) -> (StatusCode, Value) {
        let mut req = Request::builder()
            .method(method)
            .uri(format!("/api/v1{path}"));
        let body = match body {
            Some(b) => {
                req = req.header("content-type", "application/json");
                Body::from(b.to_string())
            }
            None => Body::empty(),
        };
        let res = self
            .app
            .clone()
            .oneshot(req.body(body).unwrap())
            .await
            .unwrap();
        let status = res.status();
        let bytes = res.into_body().collect().await.unwrap().to_bytes();
        let json = if bytes.is_empty() {
            Value::Null
        } else {
            serde_json::from_slice(&bytes).expect("response is JSON")
        };
        (status, json)
    }

    async fn get(&self, path: &str) -> (StatusCode, Value) {
        self.send(Method::GET, path, None).await
    }

    async fn post(&self, path: &str, body: Option<Value>) -> (StatusCode, Value) {
        self.send(Method::POST, path, body).await
    }

    /// Creates the demo cardiac emergency at Connaught Place.
    async fn create_request(&self) -> Value {
        let (status, r) = self
            .post(
                "/requests",
                Some(json!({
                    "patient_name": "Asha", "age": 52, "condition": "cardiac",
                    "severity": "critical", "notes": "Chest pain",
                    "lat": CP.0, "lng": CP.1
                })),
            )
            .await;
        assert_eq!(status, StatusCode::CREATED, "{r}");
        r
    }

    /// Advances the simulation until `done` holds for the request.
    async fn run_until(&self, id: &str, done: impl Fn(&Value) -> bool) -> Value {
        for _ in 0..2000 {
            let (_, r) = self.get(&format!("/requests/{id}")).await;
            if done(&r) {
                return r;
            }
            self.state.tick(2.0);
        }
        panic!("simulation did not reach the expected state");
    }
}

fn assert_error(res: &(StatusCode, Value), status: StatusCode, code: &str) {
    assert_eq!(res.0, status, "{}", res.1);
    assert_eq!(res.1["error"]["code"], code, "{}", res.1);
    assert!(res.1["error"]["message"]
        .as_str()
        .is_some_and(|m| !m.is_empty()));
}

#[tokio::test]
async fn health_reports_ok() {
    let api = Api::new();
    let (status, body) = api.get("/health").await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["ok"], true);
    assert!(body["version"].is_string());
}

#[tokio::test]
async fn the_seed_has_11_hospitals_and_15_ambulances() {
    let api = Api::new();
    let (_, hospitals) = api.get("/hospitals").await;
    let hospitals = hospitals.as_array().unwrap();
    assert_eq!(hospitals.len(), 11);
    let aiims = hospitals.iter().find(|h| h["id"] == "aiims").unwrap();
    assert_eq!(aiims["name"], "AIIMS Delhi");
    assert_eq!(aiims["capacity"], 40);
    assert_eq!(aiims["specialties"].as_array().unwrap().len(), 6);
    assert_eq!(aiims["lat"], 28.5672);

    let (_, ambulances) = api.get("/ambulances").await;
    let ambulances = ambulances.as_array().unwrap();
    assert_eq!(ambulances.len(), 15);
    assert_eq!(ambulances[0]["id"], "amb01");
    assert_eq!(ambulances[0]["callsign"], "DL-AMB-01");
    let busy = ambulances.iter().filter(|a| a["state"] == "busy").count();
    assert_eq!(busy, 3);
}

#[tokio::test]
async fn the_full_citizen_flow() {
    let api = Api::new();

    // 1. Citizen reports an emergency.
    let r = api.create_request().await;
    let id = r["id"].as_str().unwrap().to_string();
    assert_eq!(id, "NX-1001");
    assert_eq!(r["status"], "requested");
    assert!(r["hospital_id"].is_null() && r["ambulance_id"].is_null());
    assert_eq!(r["waiting_for_unit"], false);
    assert!(r["timeline"]["requested"].is_string());
    assert!(r["eta_to_patient_s"].is_null() && r["eta_to_hospital_s"].is_null());
    assert_eq!(r["patient_name"], "Asha");
    assert_eq!(r["vitals"], json!([]));

    // 2. The app ranks hospitals; the best one is suitable.
    let (status, matches) = api.get(&format!("/requests/{id}/matches")).await;
    assert_eq!(status, StatusCode::OK);
    let matches = matches.as_array().unwrap();
    assert_eq!(matches.len(), 11);
    assert_eq!(matches[0]["suitable"], true);
    let scores: Vec<f64> = matches
        .iter()
        .filter(|m| m["suitable"] == true)
        .map(|m| m["score"].as_f64().unwrap())
        .collect();
    assert!(scores.windows(2).all(|w| w[0] >= w[1]), "{scores:?}");
    let best = matches[0]["hospital_id"].as_str().unwrap().to_string();
    let (_, before) = api.get("/hospitals").await;
    let beds_before = before
        .as_array()
        .unwrap()
        .iter()
        .find(|h| h["id"] == best)
        .unwrap()["free_beds"]
        .as_i64()
        .unwrap();

    // 3. Dispatch: reserves a bed and assigns the nearest unit.
    let (status, r) = api
        .post(
            &format!("/requests/{id}/dispatch"),
            Some(json!({ "hospital_id": best })),
        )
        .await;
    assert_eq!(status, StatusCode::OK, "{r}");
    assert_eq!(r["status"], "dispatched");
    assert_eq!(r["hospital_id"], best);
    let unit = r["ambulance_id"].as_str().unwrap().to_string();
    assert!(r["timeline"]["dispatched"].is_string());
    assert!(r["eta_to_patient_s"].as_f64().unwrap() > 0.0);
    let (_, after) = api.get("/hospitals").await;
    let beds_after = after
        .as_array()
        .unwrap()
        .iter()
        .find(|h| h["id"] == best)
        .unwrap()["free_beds"]
        .as_i64()
        .unwrap();
    assert_eq!(beds_after, beds_before - 1);
    let (_, ambulances) = api.get("/ambulances").await;
    let u = ambulances
        .as_array()
        .unwrap()
        .iter()
        .find(|a| a["id"] == unit)
        .unwrap();
    assert_eq!(u["state"], "to_scene");
    assert_eq!(u["request_id"], id);

    // Early confirmations are refused with 409.
    assert_error(
        &api.post(&format!("/requests/{id}/pickup"), None).await,
        StatusCode::CONFLICT,
        "conflict",
    );
    assert_error(
        &api.post(&format!("/requests/{id}/handover"), None).await,
        StatusCode::CONFLICT,
        "conflict",
    );
    assert_error(
        &api.post(
            &format!("/requests/{id}/dispatch"),
            Some(json!({ "hospital_id": best })),
        )
        .await,
        StatusCode::CONFLICT,
        "conflict",
    );

    // The unit drives to the patient; the crew confirms pickup.
    let ambulance_state = |api: &Api, unit: String| {
        let state = api.state.clone();
        async move {
            state.read(|w| {
                let i = w.ambulance_idx(&unit).unwrap();
                w.ambulances[i].state.as_str().to_string()
            })
        }
    };
    for _ in 0..2000 {
        if ambulance_state(&api, unit.clone()).await == "at_scene" {
            break;
        }
        api.state.tick(2.0);
    }
    assert_eq!(ambulance_state(&api, unit.clone()).await, "at_scene");
    let (status, r) = api.post(&format!("/requests/{id}/pickup"), None).await;
    assert_eq!(status, StatusCode::OK, "{r}");
    assert_eq!(r["status"], "en_route");
    assert!(r["timeline"]["en_route"].is_string());

    // 4. The crew sends vitals; the hospital sees them on the same request.
    let (status, r) = api
        .post(
            &format!("/requests/{id}/vitals"),
            Some(json!({ "heart_rate": 112, "systolic": 90, "diastolic": 60, "spo2": 94, "note": "Sweating" })),
        )
        .await;
    assert_eq!(status, StatusCode::OK, "{r}");
    assert_eq!(r["vitals"].as_array().unwrap().len(), 1);
    assert_eq!(r["vitals"][0]["heart_rate"], 112);
    assert_eq!(r["vitals"][0]["note"], "Sweating");
    assert!(r["vitals"][0]["at"].is_string());

    // 5. The unit reaches the hospital; the hospital takes the patient.
    let r = api.run_until(&id, |r| r["status"] == "arrived").await;
    assert!(r["timeline"]["arrived"].is_string());
    assert_eq!(r["eta_to_hospital_s"], 0.0);
    let (status, r) = api.post(&format!("/requests/{id}/handover"), None).await;
    assert_eq!(status, StatusCode::OK, "{r}");
    assert_eq!(r["status"], "handed_over");
    assert!(r["timeline"]["handed_over"].is_string());
    assert_eq!(ambulance_state(&api, unit.clone()).await, "available");

    // The list shows it, and a second handover is refused.
    let (_, list) = api.get("/requests").await;
    assert_eq!(list.as_array().unwrap().len(), 1);
    assert_eq!(list[0]["status"], "handed_over");
    assert_error(
        &api.post(&format!("/requests/{id}/handover"), None).await,
        StatusCode::CONFLICT,
        "conflict",
    );
}

#[tokio::test]
async fn requests_list_newest_first_and_ids_count_up() {
    let api = Api::new();
    let a = api.create_request().await;
    let b = api.create_request().await;
    assert_eq!(a["id"], "NX-1001");
    assert_eq!(b["id"], "NX-1002");
    let (_, list) = api.get("/requests").await;
    assert_eq!(list[0]["id"], "NX-1002");
    assert_eq!(list[1]["id"], "NX-1001");
}

#[tokio::test]
async fn create_trims_and_defaults() {
    let api = Api::new();
    let (status, r) = api
        .post(
            "/requests",
            Some(
                json!({ "patient_name": "  ", "condition": "other", "severity": "stable",
                         "notes": "  ok  ", "lat": 28.6, "lng": 77.2 }),
            ),
        )
        .await;
    assert_eq!(status, StatusCode::CREATED);
    assert_eq!(r["patient_name"], "Unknown patient");
    assert!(r["age"].is_null());
    assert_eq!(r["notes"], "ok");
}

#[tokio::test]
async fn bad_input_is_a_400_in_the_error_shape() {
    let api = Api::new();
    let ok = json!({ "condition": "cardiac", "severity": "critical", "lat": 28.6, "lng": 77.2 });
    let cases = [
        json!({ "condition": "flu", "severity": "critical", "lat": 28.6, "lng": 77.2 }),
        json!({ "condition": "cardiac", "severity": "urgent", "lat": 28.6, "lng": 77.2 }),
        json!({ "condition": "cardiac", "severity": "critical", "lng": 77.2 }),
        json!({ "condition": "cardiac", "severity": "critical", "lat": 128.6, "lng": 77.2 }),
        json!({ "condition": "cardiac", "severity": "critical", "lat": 28.6, "lng": 77.2, "age": 500 }),
    ];
    for body in cases {
        assert_error(
            &api.post("/requests", Some(body)).await,
            StatusCode::BAD_REQUEST,
            "bad_request",
        );
    }
    // Not JSON at all.
    let res = api
        .app
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/requests")
                .body(Body::from("nope"))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(res.status(), StatusCode::BAD_REQUEST);
    let body: Value =
        serde_json::from_slice(&res.into_body().collect().await.unwrap().to_bytes()).unwrap();
    assert_eq!(body["error"]["code"], "bad_request");

    let (_, list) = api.get("/requests").await;
    assert!(list.as_array().unwrap().is_empty());
    assert_eq!(api.post("/requests", Some(ok)).await.0, StatusCode::CREATED);
}

#[tokio::test]
async fn unknown_things_are_404() {
    let api = Api::new();
    let r = api.create_request().await;
    let id = r["id"].as_str().unwrap();
    for path in [
        "/requests/NX-9999",
        "/requests/NX-9999/matches",
        "/nothing-here",
    ] {
        assert_error(&api.get(path).await, StatusCode::NOT_FOUND, "not_found");
    }
    for path in ["pickup", "handover"] {
        assert_error(
            &api.post(&format!("/requests/NX-9999/{path}"), None).await,
            StatusCode::NOT_FOUND,
            "not_found",
        );
    }
    assert_error(
        &api.post(
            &format!("/requests/{id}/dispatch"),
            Some(json!({ "hospital_id": "nope" })),
        )
        .await,
        StatusCode::NOT_FOUND,
        "not_found",
    );
    assert_error(
        &api.send(
            Method::PATCH,
            "/hospitals/nope/beds",
            Some(json!({ "delta": 1 })),
        )
        .await,
        StatusCode::NOT_FOUND,
        "not_found",
    );
    // The failed dispatch must not have touched the request.
    let (_, r) = api.get(&format!("/requests/{id}")).await;
    assert_eq!(r["status"], "requested");
}

#[tokio::test]
async fn dispatch_needs_a_body_with_a_hospital() {
    let api = Api::new();
    let r = api.create_request().await;
    let id = r["id"].as_str().unwrap();
    assert_error(
        &api.post(&format!("/requests/{id}/dispatch"), Some(json!({})))
            .await,
        StatusCode::BAD_REQUEST,
        "bad_request",
    );
}

#[tokio::test]
async fn beds_are_clamped_between_zero_and_capacity() {
    let api = Api::new();
    let (status, h) = api
        .send(
            Method::PATCH,
            "/hospitals/aiims/beds",
            Some(json!({ "delta": -1000 })),
        )
        .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(h["free_beds"], 0);
    let (_, h) = api
        .send(
            Method::PATCH,
            "/hospitals/aiims/beds",
            Some(json!({ "delta": 1000 })),
        )
        .await;
    assert_eq!(h["free_beds"], 40);
    let (_, h) = api
        .send(
            Method::PATCH,
            "/hospitals/aiims/beds",
            Some(json!({ "delta": -3 })),
        )
        .await;
    assert_eq!(h["free_beds"], 37);
}

#[tokio::test]
async fn a_full_hospital_drops_out_of_the_matches() {
    let api = Api::new();
    let r = api.create_request().await;
    let id = r["id"].as_str().unwrap();
    let (_, m) = api.get(&format!("/requests/{id}/matches")).await;
    let best = m[0]["hospital_id"].as_str().unwrap().to_string();
    api.send(
        Method::PATCH,
        &format!("/hospitals/{best}/beds"),
        Some(json!({ "delta": -1000 })),
    )
    .await;
    let (_, m) = api.get(&format!("/requests/{id}/matches")).await;
    assert_ne!(m[0]["hospital_id"], best.as_str());
    let full = m
        .as_array()
        .unwrap()
        .iter()
        .find(|x| x["hospital_id"] == best.as_str())
        .unwrap();
    assert_eq!(full["suitable"], false);
    assert_eq!(full["bed_score"], 0.0);
}

#[tokio::test]
async fn the_sim_speed_can_be_read_and_set() {
    let api = Api::new();
    assert_eq!(api.get("/sim").await.1, json!({ "speed": 5 }));
    let (status, body) = api
        .send(Method::PUT, "/sim", Some(json!({ "speed": 20 })))
        .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body, json!({ "speed": 20 }));
    assert_eq!(api.get("/sim").await.1, json!({ "speed": 20 }));
    for bad in [
        json!({ "speed": 3 }),
        json!({ "speed": -5 }),
        json!({ "speed": "fast" }),
        json!({}),
    ] {
        assert_error(
            &api.send(Method::PUT, "/sim", Some(bad)).await,
            StatusCode::BAD_REQUEST,
            "bad_request",
        );
    }
    assert_eq!(api.get("/sim").await.1, json!({ "speed": 20 }));
}

#[tokio::test]
async fn with_every_unit_busy_the_request_waits_and_is_served_later() {
    let api = Api::new();
    api.state.write(|w| {
        for u in &mut w.ambulances {
            u.state = nexus_server::models::AmbState::Busy;
            u.busy_remaining = 30.0;
        }
    });
    let r = api.create_request().await;
    let id = r["id"].as_str().unwrap();
    let (_, r) = api
        .post(
            &format!("/requests/{id}/dispatch"),
            Some(json!({ "hospital_id": "aiims" })),
        )
        .await;
    assert_eq!(r["status"], "requested");
    assert_eq!(r["waiting_for_unit"], true);
    assert!(r["ambulance_id"].is_null());

    let r = api.run_until(id, |r| r["status"] == "dispatched").await;
    assert_eq!(r["waiting_for_unit"], false);
    assert!(r["ambulance_id"].is_string());
}

#[tokio::test]
async fn requests_survive_a_restart() {
    let path = std::env::temp_dir().join(format!(
        "nexus-test-{}-{}.db",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    let path_str = path.to_str().unwrap().to_string();

    let id;
    let beds_after;
    {
        let api = Api::with_state(Arc::new(AppState::open(&path_str, 7).unwrap()));
        let r = api.create_request().await;
        id = r["id"].as_str().unwrap().to_string();
        let (_, r) = api
            .post(
                &format!("/requests/{id}/dispatch"),
                Some(json!({ "hospital_id": "aiims" })),
            )
            .await;
        assert_eq!(r["status"], "dispatched");
        api.post(
            &format!("/requests/{id}/vitals"),
            Some(json!({ "heart_rate": 100, "note": "ok" })),
        )
        .await;
        api.send(Method::PUT, "/sim", Some(json!({ "speed": 20 })))
            .await;
        // Let it drive for a while so state changes land in the database.
        api.run_until(&id, |r| r["status"] == "en_route").await;
        let (_, h) = api.get("/hospitals").await;
        beds_after = h
            .as_array()
            .unwrap()
            .iter()
            .find(|h| h["id"] == "aiims")
            .unwrap()["free_beds"]
            .clone();
    }

    {
        let api = Api::with_state(Arc::new(AppState::open(&path_str, 7).unwrap()));
        let (status, r) = api.get(&format!("/requests/{id}")).await;
        assert_eq!(status, StatusCode::OK, "{r}");
        assert_eq!(r["status"], "en_route");
        assert_eq!(r["hospital_id"], "aiims");
        assert!(r["ambulance_id"].is_string());
        assert_eq!(r["vitals"].as_array().unwrap().len(), 1);
        assert_eq!(r["vitals"][0]["note"], "ok");
        for s in ["requested", "dispatched", "en_route"] {
            assert!(r["timeline"][s].is_string(), "timeline.{s}");
        }
        assert_eq!(api.get("/sim").await.1, json!({ "speed": 20 }));
        let (_, h) = api.get("/hospitals").await;
        let aiims = h
            .as_array()
            .unwrap()
            .iter()
            .find(|h| h["id"] == "aiims")
            .unwrap();
        assert_eq!(aiims["free_beds"], beds_after);
        assert_eq!(aiims["specialties"].as_array().unwrap().len(), 6);
        let (_, a) = api.get("/ambulances").await;
        assert_eq!(a.as_array().unwrap().len(), 15);

        // The sim carries on from where it was, and ids continue.
        let r = api.run_until(&id, |r| r["status"] == "arrived").await;
        assert_eq!(r["status"], "arrived");
        assert_eq!(api.create_request().await["id"], "NX-1002");
    }

    for suffix in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(format!("{path_str}{suffix}"));
    }
}

type Ws =
    tokio_tungstenite::WebSocketStream<tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>>;

async fn next_frame(ws: &mut Ws) -> Value {
    let msg = tokio::time::timeout(Duration::from_secs(5), ws.next())
        .await
        .expect("frame in time")
        .expect("socket open")
        .expect("no error");
    serde_json::from_str::<Value>(msg.to_text().unwrap()).unwrap()
}

#[tokio::test]
async fn the_websocket_sends_a_snapshot_then_live_events() {
    let state = Arc::new(AppState::in_memory(7));
    let app = router(state.clone());
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });

    let (mut ws, _) = tokio_tungstenite::connect_async(format!("ws://{addr}/api/v1/ws"))
        .await
        .unwrap();

    let snap = next_frame(&mut ws).await;
    assert_eq!(snap["type"], "snapshot");
    assert_eq!(snap["hospitals"].as_array().unwrap().len(), 11);
    assert_eq!(snap["ambulances"].as_array().unwrap().len(), 15);
    assert_eq!(snap["requests"], json!([]));
    assert_eq!(snap["sim"], json!({ "speed": 5 }));

    // A REST command shows up as a `request` event.
    let api = Api::with_state(state.clone());
    let r = api.create_request().await;
    let ev = next_frame(&mut ws).await;
    assert_eq!(ev["type"], "request");
    assert_eq!(ev["request"]["id"], r["id"]);
    assert_eq!(ev["request"]["status"], "requested");

    // Dispatch changes a hospital, a unit and the request.
    let id = r["id"].as_str().unwrap();
    api.post(
        &format!("/requests/{id}/dispatch"),
        Some(json!({ "hospital_id": "aiims" })),
    )
    .await;
    let mut seen = Vec::new();
    for _ in 0..3 {
        seen.push(
            next_frame(&mut ws).await["type"]
                .as_str()
                .unwrap()
                .to_string(),
        );
    }
    seen.sort();
    assert_eq!(seen, ["ambulances", "hospital", "request"]);

    // Speed changes and ticks are broadcast too.
    api.send(Method::PUT, "/sim", Some(json!({ "speed": 20 })))
        .await;
    let ev = next_frame(&mut ws).await;
    assert_eq!(ev, json!({ "type": "sim", "speed": 20 }));
    state.tick(1.0);
    let mut types = Vec::new();
    for _ in 0..2 {
        types.push(
            next_frame(&mut ws).await["type"]
                .as_str()
                .unwrap()
                .to_string(),
        );
    }
    assert!(types.contains(&"ambulances".to_string()), "{types:?}");
    assert!(types.contains(&"request".to_string()), "{types:?}");

    // A new client gets the current world in its snapshot.
    let (mut ws2, _) = tokio_tungstenite::connect_async(format!("ws://{addr}/api/v1/ws"))
        .await
        .unwrap();
    let snap2 = next_frame(&mut ws2).await;
    assert_eq!(snap2["type"], "snapshot");
    assert_eq!(snap2["requests"].as_array().unwrap().len(), 1);
    assert_eq!(snap2["sim"], json!({ "speed": 20 }));
}

#[tokio::test]
async fn a_client_that_falls_behind_gets_a_snapshot_and_no_stale_frames_after_it() {
    let state = Arc::new(AppState::in_memory(7));
    let app = router(state.clone());
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    let (mut ws, _) = tokio_tungstenite::connect_async(format!("ws://{addr}/api/v1/ws"))
        .await
        .unwrap();
    assert_eq!(next_frame(&mut ws).await["type"], "snapshot");

    // A dozen units driving, so every tick produces plenty of frames.
    let api = Api::with_state(state.clone());
    for _ in 0..12 {
        let r = api.create_request().await;
        let id = r["id"].as_str().unwrap().to_string();
        api.post(
            &format!("/requests/{id}/dispatch"),
            Some(json!({ "hospital_id": "aiims" })),
        )
        .await;
    }
    // The client reads nothing while the world moves on, far past the 1024 frames the
    // broadcast channel keeps, so the server has to resync it.
    for _ in 0..1500 {
        state.tick(1.0);
    }
    tokio::time::sleep(Duration::from_millis(200)).await;

    // Reading again, the server resyncs the client with a second snapshot...
    let mut resynced = false;
    for _ in 0..200_000 {
        if next_frame(&mut ws).await["type"] == "snapshot" {
            resynced = true;
            break;
        }
    }
    assert!(resynced, "never got a resync snapshot");
    // ...and nothing older than that snapshot may follow it: the world has not moved since.
    let stale = tokio::time::timeout(Duration::from_millis(500), ws.next()).await;
    assert!(
        stale.is_err(),
        "stale frames arrived after the resync snapshot"
    );
}
