//! Nexus server: the shared emergency-response simulation behind `docs/API.md`.

pub mod api;
pub mod db;
pub mod error;
pub mod geo;
pub mod matching;
pub mod models;
pub mod seed;
pub mod state;
pub mod world;

pub use api::router;
pub use state::AppState;
