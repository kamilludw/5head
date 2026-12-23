//! The little that the three services share.

use std::io;

use axum::extract::rejection::JsonRejection;
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use axum::serve::ListenerExt;
use axum::{Json, Router};
use serde_json::{Value, json};
use tokio::net::TcpListener;

pub enum Error {
    BadRequest,
    NotFound,
}

impl IntoResponse for Error {
    fn into_response(self) -> Response {
        let (status, code) = match self {
            Self::BadRequest => (StatusCode::BAD_REQUEST, "bad_request"),
            Self::NotFound => (StatusCode::NOT_FOUND, "not_found"),
        };
        (status, Json(json!({ "error": code }))).into_response()
    }
}

impl From<JsonRejection> for Error {
    fn from(_: JsonRejection) -> Self {
        Self::BadRequest
    }
}

pub async fn ok() -> Json<Value> {
    Json(json!({ "ok": true }))
}

/// Adds /healthz and the answer to unknown routes, and serves on `PORT`.
pub async fn serve(router: Router) -> io::Result<()> {
    let router = router
        .route("/healthz", get(ok))
        .fallback(async || Error::NotFound)
        .method_not_allowed_fallback(async || Error::NotFound);
    let port = std::env::var("PORT").unwrap_or_else(|_| "8080".into());
    // The other runtimes turn Nagle's algorithm off by default; axum leaves it on.
    let listener = TcpListener::bind(format!("0.0.0.0:{port}")).await?.tap_io(|stream| {
        let _ = stream.set_nodelay(true);
    });
    axum::serve(listener, router).await
}
