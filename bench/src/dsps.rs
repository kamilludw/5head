use std::str::FromStr;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::Duration;

use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpSocket, TcpStream};
use tokio::time::sleep;

use crate::Result;
use crate::rng::Rng;

/// `Good`: all eight answer in 2 to 22 ms, 10% no-bids, 1% too late.
/// `Failing`: DSPs 4 to 7 are respectively often late, often 500, often garbage or cut off, and dead.
#[derive(Clone, Copy, PartialEq)]
pub enum Mode {
    Good,
    Failing,
}

impl FromStr for Mode {
    type Err = String;

    fn from_str(name: &str) -> std::result::Result<Self, String> {
        match name {
            "good" => Ok(Self::Good),
            "failing" => Ok(Self::Failing),
            _ => Err(format!("no mode {name}")),
        }
    }
}

enum Behaviour {
    Bid,
    NoBid,
    ServerError,
    Garbage,
    HangUp,
}

const TOO_LATE: Duration = Duration::from_millis(200);

pub async fn serve(mode: Mode) -> Result<()> {
    static CONNECTIONS: AtomicU32 = AtomicU32::new(0);
    let socket = TcpSocket::new_v4()?;
    socket.set_reuseaddr(true)?;
    socket.bind(([0, 0, 0, 0], 9000).into())?;
    // The usual 1024 overflow when a client without a large pool reconnects, and a dropped SYN costs it a second.
    let listener = socket.listen(65_535)?;
    loop {
        let (stream, _) = listener.accept().await?;
        let seed = CONNECTIONS.fetch_add(1, Ordering::Relaxed);
        tokio::spawn(async move {
            // A client that gives up at its deadline just closes the connection.
            let _ = answer(stream, mode, Rng::new(seed)).await;
        });
    }
}

fn behave(mode: Mode, dsp: u32, rng: &mut Rng) -> (Duration, Behaviour) {
    let delay = if rng.below(100) == 0 { TOO_LATE } else { Duration::from_micros(rng.between(2_000, 22_000).into()) };
    let usual = if rng.below(10) == 0 { Behaviour::NoBid } else { Behaviour::Bid };
    if mode == Mode::Good {
        return (delay, usual);
    }
    match (dsp, rng.below(100)) {
        (4, 0..30) | (7, _) => (TOO_LATE, usual),
        (5, 0..20) => (delay, Behaviour::ServerError),
        (6, 0..20) => (delay, Behaviour::Garbage),
        (6, 20..30) => (delay, Behaviour::HangUp),
        _ => (delay, usual),
    }
}

async fn answer(mut stream: TcpStream, mode: Mode, mut rng: Rng) -> std::io::Result<()> {
    stream.set_nodelay(true)?;
    let mut buffer = Vec::with_capacity(4096);
    loop {
        let (dsp, length) = loop {
            if let Some(request) = parse(&buffer) {
                break request;
            }
            if stream.read_buf(&mut buffer).await? == 0 {
                return Ok(());
            }
        };
        buffer.drain(..length);
        let (delay, behaviour) = behave(mode, dsp, &mut rng);
        sleep(delay).await;
        let (status, body) = match behaviour {
            Behaviour::Bid => {
                let price = rng.between(100, 3000);
                ("200 OK", format!(r#"{{"adId":"ad-{dsp}-{price}","priceCents":{price},"currency":"EUR"}}"#))
            }
            Behaviour::NoBid => {
                stream.write_all(b"HTTP/1.1 204 No Content\r\n\r\n").await?;
                continue;
            }
            Behaviour::ServerError => ("500 Internal Server Error", r#"{"error":"boom"}"#.into()),
            Behaviour::Garbage => ("200 OK", r#"{"adId":"ad","priceCe"#.into()),
            Behaviour::HangUp => return Ok(()),
        };
        let head =
            format!("HTTP/1.1 {status}\r\ncontent-type: application/json\r\ncontent-length: {}\r\n\r\n", body.len());
        stream.write_all((head + &body).as_bytes()).await?;
    }
}

/// The DSP in the path and the length of the first complete request.
fn parse(bytes: &[u8]) -> Option<(u32, usize)> {
    let mut headers = [httparse::EMPTY_HEADER; 32];
    let mut request = httparse::Request::new(&mut headers);
    let head = match request.parse(bytes) {
        Ok(httparse::Status::Complete(length)) => length,
        _ => return None,
    };
    let dsp = request.path?.trim_start_matches('/').parse().ok()?;
    let length = request.headers.iter().find(|h| h.name.eq_ignore_ascii_case("content-length"))?;
    let end = head + str::from_utf8(length.value).ok()?.parse::<usize>().ok()?;
    (bytes.len() >= end).then_some((dsp, end))
}
