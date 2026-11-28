use std::sync::Arc;
use std::time::Duration;

use nexus_server::world::TICK_MS;
use nexus_server::{router, AppState};
use tokio::net::TcpListener;
use tokio::time::{interval, MissedTickBehavior};

fn env_or<T: std::str::FromStr>(name: &str, default: T) -> T {
    std::env::var(name)
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(default)
}

#[tokio::main]
async fn main() {
    let port: u16 = env_or("PORT", 8080);
    let db_path: String = env_or("NEXUS_DB", "nexus.db".to_string());
    let seed: u64 = env_or("NEXUS_SEED", 7);

    let state = match AppState::open(&db_path, seed) {
        Ok(s) => Arc::new(s),
        Err(e) => {
            eprintln!("error: could not open database {db_path}: {e}");
            std::process::exit(1);
        }
    };

    let ticker = state.clone();
    tokio::spawn(async move {
        let mut every = interval(Duration::from_millis(TICK_MS));
        every.set_missed_tick_behavior(MissedTickBehavior::Skip);
        loop {
            every.tick().await;
            ticker.tick_realtime();
        }
    });

    let listener = match TcpListener::bind(("0.0.0.0", port)).await {
        Ok(l) => l,
        Err(e) => {
            eprintln!("error: could not listen on port {port}: {e}");
            std::process::exit(1);
        }
    };
    println!("Nexus server listening on http://0.0.0.0:{port}/api/v1 (database: {db_path})");
    println!("Phones on the same Wi-Fi: http://<this PC's LAN IP>:{port}/api/v1");

    let shutdown = async {
        let _ = tokio::signal::ctrl_c().await;
        println!("shutting down");
    };
    if let Err(e) = axum::serve(listener, router(state))
        .with_graceful_shutdown(shutdown)
        .await
    {
        eprintln!("error: {e}");
        std::process::exit(1);
    }
}
