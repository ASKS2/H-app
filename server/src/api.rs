//! REST endpoints and the WebSocket, exactly as in `docs/API.md`.

use std::sync::Arc;

use axum::body::Bytes;
use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::{Path, State};
use axum::http::StatusCode;
use axum::response::Response;
use axum::routing::{get, patch, post};
use axum::{Json, Router};
use serde::de::DeserializeOwned;
use serde::Deserialize;
use serde_json::{json, Value};
use tokio::sync::broadcast::error::RecvError;

use crate::error::ApiError;
use crate::models::{Ambulance, Hospital, HospitalMatch, NewRequest, RequestView, VitalsInput};
use crate::state::AppState;

type Shared = Arc<AppState>;

/// Builds the router: everything under `/api/v1`, plus `/health` at the root.
pub fn router(state: Shared) -> Router {
    let api = Router::new()
        .route("/health", get(health))
        .route("/hospitals", get(list_hospitals))
        .route("/hospitals/{id}/beds", patch(adjust_beds))
        .route("/ambulances", get(list_ambulances))
        .route("/requests", get(list_requests).post(create_request))
        .route("/requests/{id}", get(get_request))
        .route("/requests/{id}/matches", get(request_matches))
        .route("/requests/{id}/dispatch", post(dispatch))
        .route("/requests/{id}/pickup", post(pickup))
        .route("/requests/{id}/vitals", post(add_vitals))
        .route("/requests/{id}/handover", post(handover))
        .route("/sim", get(get_sim).put(put_sim))
        .route("/ws", get(ws_handler));
    Router::new()
        .route("/health", get(health))
        .nest("/api/v1", api)
        .fallback(fallback)
        .with_state(state)
}

/// Parses a JSON body, answering 400 in the API error shape when it is wrong.
fn parse<T: DeserializeOwned>(body: &[u8]) -> Result<T, ApiError> {
    serde_json::from_slice(body)
        .map_err(|e| ApiError::bad_request(format!("invalid request body: {e}")))
}

async fn fallback() -> ApiError {
    ApiError::not_found("no such endpoint")
}

async fn health() -> Json<Value> {
    Json(json!({ "ok": true, "version": env!("CARGO_PKG_VERSION") }))
}

async fn list_hospitals(State(s): State<Shared>) -> Json<Vec<Hospital>> {
    Json(s.read(|w| w.hospitals.clone()))
}

#[derive(Deserialize)]
struct BedsBody {
    delta: i64,
}

async fn adjust_beds(
    State(s): State<Shared>,
    Path(id): Path<String>,
    body: Bytes,
) -> Result<Json<Hospital>, ApiError> {
    let body: BedsBody = parse(&body)?;
    s.write(|w| w.adjust_beds(&id, body.delta)).map(Json)
}

async fn list_ambulances(State(s): State<Shared>) -> Json<Vec<Ambulance>> {
    Json(s.read(|w| w.ambulance_views()))
}

async fn list_requests(State(s): State<Shared>) -> Json<Vec<RequestView>> {
    Json(s.read(|w| w.request_views()))
}

async fn create_request(
    State(s): State<Shared>,
    body: Bytes,
) -> Result<(StatusCode, Json<RequestView>), ApiError> {
    let input: NewRequest = parse(&body)?;
    let view = s.write(|w| w.create_request(input))?;
    Ok((StatusCode::CREATED, Json(view)))
}

async fn get_request(
    State(s): State<Shared>,
    Path(id): Path<String>,
) -> Result<Json<RequestView>, ApiError> {
    s.read(|w| w.request(&id)).map(Json)
}

async fn request_matches(
    State(s): State<Shared>,
    Path(id): Path<String>,
) -> Result<Json<Vec<HospitalMatch>>, ApiError> {
    s.read(|w| w.matches(&id)).map(Json)
}

#[derive(Deserialize)]
struct DispatchBody {
    hospital_id: String,
}

async fn dispatch(
    State(s): State<Shared>,
    Path(id): Path<String>,
    body: Bytes,
) -> Result<Json<RequestView>, ApiError> {
    let body: DispatchBody = parse(&body)?;
    s.write(|w| w.dispatch(&id, &body.hospital_id)).map(Json)
}

async fn pickup(
    State(s): State<Shared>,
    Path(id): Path<String>,
) -> Result<Json<RequestView>, ApiError> {
    s.write(|w| w.pickup(&id)).map(Json)
}

async fn add_vitals(
    State(s): State<Shared>,
    Path(id): Path<String>,
    body: Bytes,
) -> Result<Json<RequestView>, ApiError> {
    let input: VitalsInput = parse(&body)?;
    s.write(|w| w.add_vitals(&id, input)).map(Json)
}

async fn handover(
    State(s): State<Shared>,
    Path(id): Path<String>,
) -> Result<Json<RequestView>, ApiError> {
    s.write(|w| w.handover(&id)).map(Json)
}

#[derive(Deserialize)]
struct SpeedBody {
    speed: i64,
}

async fn get_sim(State(s): State<Shared>) -> Json<Value> {
    Json(json!({ "speed": s.read(|w| w.speed) }))
}

async fn put_sim(State(s): State<Shared>, body: Bytes) -> Result<Json<Value>, ApiError> {
    let body: SpeedBody = parse(&body)?;
    let speed =
        u32::try_from(body.speed).map_err(|_| ApiError::bad_request("speed must be 1, 5 or 20"))?;
    let speed = s.write(|w| w.set_speed(speed))?;
    Ok(Json(json!({ "speed": speed })))
}

// ---------------------------------------------------------------- WebSocket

async fn ws_handler(ws: WebSocketUpgrade, State(s): State<Shared>) -> Response {
    ws.on_upgrade(move |socket| ws_session(socket, s))
}

/// Sends a snapshot, then every change, until the client goes away.
async fn ws_session(mut socket: WebSocket, state: Shared) {
    let (snapshot, mut rx) = state.snapshot_and_subscribe();
    if socket.send(Message::Text(snapshot.into())).await.is_err() {
        return;
    }
    loop {
        tokio::select! {
            msg = rx.recv() => {
                let frame = match msg {
                    Ok(frame) => frame,
                    // This client fell behind. Resync it with a fresh snapshot AND a fresh
                    // subscription taken together, so the frames still buffered in the old
                    // receiver (all older than the snapshot) are dropped, not replayed after it.
                    Err(RecvError::Lagged(_)) => {
                        let (snapshot, fresh) = state.snapshot_and_subscribe();
                        rx = fresh;
                        snapshot
                    }
                    Err(RecvError::Closed) => break,
                };
                if socket.send(Message::Text(frame.into())).await.is_err() {
                    break;
                }
            }
            incoming = socket.recv() => match incoming {
                // Clients send nothing; this just notices a closed connection.
                None | Some(Err(_)) | Some(Ok(Message::Close(_))) => break,
                Some(Ok(_)) => {}
            },
        }
    }
}
