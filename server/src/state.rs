//! Shared application state: the world, its database and the WebSocket broadcast.

use std::sync::{Mutex, MutexGuard};

use tokio::sync::broadcast;

use crate::db::{Db, DbResult};
use crate::world::{World, TICK_MS};

struct Inner {
    world: World,
    db: Db,
}

pub struct AppState {
    inner: Mutex<Inner>,
    tx: broadcast::Sender<String>,
}

impl AppState {
    /// Opens the database at `db_path` (`":memory:"` for none). A new database is
    /// seeded from `seed`; an existing one is loaded, so requests survive restarts.
    pub fn open(db_path: &str, seed: u64) -> DbResult<AppState> {
        let mut db = Db::open(db_path)?;
        let world = if db.is_seeded()? {
            World::restore(db.load()?, seed)
        } else {
            let world = World::seeded(seed);
            db.save_seed(&world)?;
            world
        };
        let (tx, _) = broadcast::channel(1024);
        Ok(AppState {
            inner: Mutex::new(Inner { world, db }),
            tx,
        })
    }

    /// A throwaway state with no file on disk (tests).
    pub fn in_memory(seed: u64) -> AppState {
        AppState::open(":memory:", seed).expect("in-memory database")
    }

    fn lock(&self) -> MutexGuard<'_, Inner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Reads the world without changing it.
    pub fn read<R>(&self, f: impl FnOnce(&World) -> R) -> R {
        f(&self.lock().world)
    }

    /// Runs a change, then persists and broadcasts whatever it touched.
    pub fn write<R>(&self, f: impl FnOnce(&mut World) -> R) -> R {
        let mut guard = self.lock();
        let inner = &mut *guard;
        let result = f(&mut inner.world);
        let changes = inner.world.take_changes();
        if let Err(e) = inner.db.apply(&changes) {
            eprintln!("warning: could not save to the database: {e}");
        }
        for msg in changes.messages() {
            // No receivers is fine: nobody is connected.
            let _ = self.tx.send(msg);
        }
        result
    }

    /// Advances the simulation by `dt` simulated seconds.
    pub fn tick(&self, dt: f64) {
        self.write(|w| w.tick(dt));
    }

    /// One real-time tick: 250 ms of wall clock times the current speed.
    pub fn tick_realtime(&self) {
        self.write(|w| {
            let dt = TICK_MS as f64 / 1000.0 * f64::from(w.speed);
            w.tick(dt);
        });
    }

    /// A consistent snapshot frame plus a receiver for every change after it.
    pub fn snapshot_and_subscribe(&self) -> (String, broadcast::Receiver<String>) {
        let guard = self.lock();
        let rx = self.tx.subscribe();
        (guard.world.snapshot().to_string(), rx)
    }

    pub fn snapshot(&self) -> String {
        self.read(|w| w.snapshot().to_string())
    }
}
