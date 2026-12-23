use std::collections::HashMap;
use std::io;
use std::sync::{Arc, RwLock};

use axum::extract::rejection::JsonRejection;
use axum::extract::{Path, State};
use axum::routing::get;
use axum::{Json, Router};
use serde::{Deserialize, Serialize};
use web::Error;

#[derive(Clone, Serialize)]
struct Entry {
    key: String,
    value: String,
    version: u32,
}

#[derive(Deserialize)]
struct Write {
    value: String,
}

#[derive(Serialize)]
struct Written {
    key: String,
    version: u32,
}

type Entries = Arc<RwLock<HashMap<String, Entry>>>;

async fn read(State(entries): State<Entries>, Path(key): Path<String>) -> Result<Json<Entry>, Error> {
    let entries = entries.read().expect("no writer panics");
    entries.get(&key).cloned().map(Json).ok_or(Error::NotFound)
}

async fn write(
    State(entries): State<Entries>,
    Path(key): Path<String>,
    body: Result<Json<Write>, JsonRejection>,
) -> Result<Json<Written>, Error> {
    let Json(Write { value }) = body?;
    let mut entries = entries.write().expect("no writer panics");
    let version = entries.get(&key).map_or(0, |entry| entry.version) + 1;
    entries.insert(key.clone(), Entry { key: key.clone(), value, version });
    Ok(Json(Written { key, version }))
}

#[tokio::main]
async fn main() -> io::Result<()> {
    web::serve(Router::new().route("/kv/{key}", get(read).put(write)).with_state(Entries::default())).await
}
