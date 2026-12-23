use std::io;
use std::str::FromStr;
use std::sync::Arc;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::Duration;

use serde_json::json;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio::net::tcp::OwnedWriteHalf;
use tokio::sync::Notify;
use tokio::time::{Instant, sleep, timeout};

use crate::Result;
use crate::http::Connection;

#[derive(Clone, Copy, PartialEq)]
pub enum Kind {
    Ws,
    Sse,
}

impl FromStr for Kind {
    type Err = String;

    fn from_str(name: &str) -> std::result::Result<Self, String> {
        match name {
            "ws" => Ok(Self::Ws),
            "sse" => Ok(Self::Sse),
            _ => Err(format!("no kind {name}")),
        }
    }
}

const BROADCASTS: u32 = 20;
const HEARTBEAT: Duration = Duration::from_secs(10);

/// Counts complete messages over all connections, and wakes whoever waits for the last one.
#[derive(Default)]
struct Received {
    messages: AtomicU32,
    target: AtomicU32,
    reached: Notify,
}

impl Received {
    fn add(&self, n: u32) {
        let before = self.messages.fetch_add(n, Ordering::AcqRel);
        let target = self.target.load(Ordering::Acquire);
        if before < target && before + n >= target {
            self.reached.notify_one();
        }
    }

    fn expect(&self, more: u32) {
        self.target.store(self.messages.load(Ordering::Acquire) + more, Ordering::Release);
    }
}

/// Prints a line after each phase, so the caller can read the server's memory and CPU in between.
pub async fn run(addr: &str, kind: Kind, count: u32) -> Result<()> {
    let received = Arc::new(Received::default());
    let mut writers = Vec::new();
    for _ in 0..count {
        let stream = open(addr, kind).await?;
        let (mut reader, writer) = stream.into_split();
        writers.push(writer);
        let received = Arc::clone(&received);
        tokio::spawn(async move {
            let mut buffer = [0; 4096];
            // Every message carries exactly one '!', so counting those needs no framing.
            while let Ok(n @ 1..) = reader.read(&mut buffer).await {
                let messages = buffer[..n].iter().filter(|&&b| b == b'!').count();
                if messages > 0 {
                    received.add(messages as u32);
                }
            }
        });
    }
    println!("{}", json!({ "phase": "connected", "count": count }));
    sleep(Duration::from_secs(4)).await;
    println!("{}", json!({ "phase": "settled" }));

    if kind == Kind::Ws {
        received.expect(count);
        heartbeat(&mut writers).await?;
        timeout(Duration::from_secs(5), received.reached.notified()).await.map_err(|_| "heartbeats went missing")?;
    } else {
        sleep(HEARTBEAT).await;
    }
    println!("{}", json!({ "phase": "heartbeats" }));

    let mut control = Connection::open(addr).await?;
    let mut last_receiver_ms = Vec::new();
    for _ in 0..BROADCASTS {
        received.expect(count);
        let start = Instant::now();
        let text = "price update for all of you!";
        let request = format!(
            "POST /broadcast HTTP/1.1\r\nhost: bench\r\ncontent-type: text/plain\r\ncontent-length: {}\r\n\r\n{text}",
            text.len()
        );
        control.send(request.as_bytes()).await?;
        timeout(Duration::from_secs(20), received.reached.notified()).await.map_err(|_| "a broadcast went missing")?;
        last_receiver_ms.push(start.elapsed().as_secs_f64() * 1e3);
        sleep(Duration::from_millis(100)).await;
    }
    println!("{}", json!({ "phase": "broadcasts", "lastReceiverMs": last_receiver_ms }));
    Ok(())
}

/// One small message per connection, spread evenly over ten seconds.
async fn heartbeat(writers: &mut [OwnedWriteHalf]) -> io::Result<()> {
    let start = Instant::now();
    let count = writers.len() as u32;
    for (i, writer) in writers.iter_mut().enumerate() {
        // A masked text frame with an all-zero mask.
        writer.write_all(b"\x81\x84\0\0\0\0bea!".as_slice()).await?;
        let due = HEARTBEAT * i as u32 / count;
        if due > start.elapsed() + Duration::from_millis(1) {
            sleep(due - start.elapsed()).await;
        }
    }
    Ok(())
}

async fn open(addr: &str, kind: Kind) -> Result<TcpStream> {
    let mut stream = TcpStream::connect(addr).await?;
    stream.set_nodelay(true)?;
    let (request, status) = match kind {
        Kind::Ws => (
            "GET /ws HTTP/1.1\r\nhost: bench\r\nconnection: Upgrade\r\nupgrade: websocket\r\nsec-websocket-version: 13\r\nsec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n",
            "HTTP/1.1 101",
        ),
        Kind::Sse => ("GET /events HTTP/1.1\r\nhost: bench\r\naccept: text/event-stream\r\n\r\n", "HTTP/1.1 200"),
    };
    stream.write_all(request.as_bytes()).await?;
    let mut head = Vec::new();
    while !head.ends_with(b"\r\n\r\n") {
        head.push(stream.read_u8().await?);
    }
    if !head.starts_with(status.as_bytes()) {
        return Err(String::from_utf8_lossy(&head).into_owned().into());
    }
    Ok(stream)
}
