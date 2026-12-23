use std::convert::Infallible;
use std::io;

use axum::extract::State;
use axum::extract::ws::{Message, Utf8Bytes, WebSocket, WebSocketUpgrade};
use axum::response::sse::{Event, Sse};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use futures_util::stream;
use serde_json::Value;
use tokio::sync::broadcast::error::RecvError;
use tokio::sync::broadcast::{Receiver, Sender, channel};

/// How many messages a slow client may fall behind before it is dropped.
const QUEUE_LENGTH: usize = 16;

type Hub = Sender<Utf8Bytes>;

async fn open_socket(State(hub): State<Hub>, upgrade: WebSocketUpgrade) -> Response {
    upgrade.on_upgrade(move |socket| serve_socket(socket, hub.subscribe()))
}

async fn serve_socket(mut socket: WebSocket, mut messages: Receiver<Utf8Bytes>) {
    loop {
        let reply = tokio::select! {
            incoming = socket.recv() => match incoming {
                Some(Ok(message @ (Message::Text(_) | Message::Binary(_)))) => message,
                Some(Ok(Message::Ping(_) | Message::Pong(_))) => continue,
                Some(Ok(Message::Close(_)) | Err(_)) | None => return,
            },
            message = messages.recv() => match message {
                Ok(text) => Message::Text(text),
                Err(RecvError::Lagged(_) | RecvError::Closed) => return,
            },
        };
        if socket.send(reply).await.is_err() {
            return;
        }
    }
}

async fn open_events(State(hub): State<Hub>) -> impl IntoResponse {
    Sse::new(stream::unfold(hub.subscribe(), async |mut messages| {
        let text = messages.recv().await.ok()?;
        Some((Ok::<_, Infallible>(Event::default().data(text.as_str())), messages))
    }))
}

async fn broadcast(State(hub): State<Hub>, text: String) -> Json<Value> {
    // It only fails when nobody listens.
    let _ = hub.send(text.into());
    web::ok().await
}

#[tokio::main]
async fn main() -> io::Result<()> {
    let (hub, _) = channel(QUEUE_LENGTH);
    let router = Router::new()
        .route("/ws", get(open_socket))
        .route("/events", get(open_events))
        .route("/broadcast", post(broadcast))
        .with_state(hub);
    web::serve(router).await
}
