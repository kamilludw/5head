mod app;
mod auth;
mod domain;
mod error;

use std::env;
use std::error::Error;

use axum::serve::ListenerExt;
use deadpool_postgres::{Manager, Pool};
use tokio::net::TcpListener;
use tokio_postgres::NoTls;

#[tokio::main]
async fn main() -> Result<(), Box<dyn Error>> {
    let manager = Manager::new(env::var("DATABASE_URL")?.parse()?, NoTls);
    let pool_size = env::var("POOL_SIZE").map_or(Ok(16), |n| n.parse())?;
    let db = Pool::builder(manager).max_size(pool_size).build()?;
    let app = app::App { db, secret: env::var("AUTH_SECRET")?.into_bytes() };

    let port: u16 = env::var("PORT").map_or(Ok(8080), |port| port.parse())?;
    // The other runtimes turn Nagle's algorithm off by default; axum leaves it on.
    let listener = TcpListener::bind(("0.0.0.0", port)).await?.tap_io(|stream| {
        let _ = stream.set_nodelay(true);
    });
    axum::serve(listener, app::router(app)).await?;
    Ok(())
}
