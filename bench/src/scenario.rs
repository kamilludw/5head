use std::str::FromStr;

use hmac::{Hmac, KeyInit, Mac};
use sha2::Sha256;

use crate::rng::Rng;

/// What one kind of client asks for, over and over.
#[derive(Clone, Copy)]
pub enum Scenario {
    Healthz,
    Market,
    List,
    Order,
    Portfolio,
    Analytics,
    Simulate,
    Csv,
    /// 50% market, 15% list, 20% order, 10% portfolio, 5% analytics.
    Mixed,
    Bid,
    /// 80% reads, 20% writes over 1000 keys.
    Kv,
}

impl FromStr for Scenario {
    type Err = String;

    fn from_str(name: &str) -> Result<Self, String> {
        Ok(match name {
            "healthz" => Self::Healthz,
            "market" => Self::Market,
            "list" => Self::List,
            "order" => Self::Order,
            "portfolio" => Self::Portfolio,
            "analytics" => Self::Analytics,
            "simulate" => Self::Simulate,
            "csv" => Self::Csv,
            "mixed" => Self::Mixed,
            "bid" => Self::Bid,
            "kv" => Self::Kv,
            _ => return Err(format!("no scenario {name}")),
        })
    }
}

impl Scenario {
    pub fn next_request(self, rng: &mut Rng) -> Vec<u8> {
        match self {
            Self::Healthz => get("/healthz", ""),
            Self::Market => get(&format!("/markets/{}", rng.between(1, 200)), ""),
            Self::List => get(&format!("/markets?limit=50&after={}", rng.below(150)), ""),
            Self::Order => {
                let side = if rng.below(2) == 0 { "yes" } else { "no" };
                let (price, qty) = (rng.between(35, 65), rng.between(1, 20));
                let body = format!(r#"{{"outcome":"{side}","price":{price},"qty":{qty}}}"#);
                let market = rng.between(1, 200);
                with_body("POST", &format!("/markets/{market}/orders"), &bearer(rng.between(1, 1000)), &body)
            }
            Self::Portfolio => get("/me/portfolio", &bearer(rng.between(1, 1000))),
            Self::Analytics => get(&format!("/markets/{}/analytics", rng.between(1, 50)), ""),
            Self::Simulate => {
                let body = format!(r#"{{"paths":1000,"steps":200,"seed":{}}}"#, rng.next_u32());
                with_body("POST", &format!("/markets/{}/simulate", rng.between(1, 200)), "", &body)
            }
            Self::Csv => get(&format!("/markets/{}/trades.csv", rng.between(1, 50)), ""),
            Self::Mixed => match rng.below(100) {
                0..50 => Self::Market,
                50..65 => Self::List,
                65..85 => Self::Order,
                85..95 => Self::Portfolio,
                _ => Self::Analytics,
            }
            .next_request(rng),
            Self::Bid => {
                let (id, screen) = (rng.next_u32(), rng.between(1, 50_000));
                let (floor, category) = (rng.between(50, 500), rng.below(24));
                let body = format!(
                    r#"{{"id":"r-{id}","screenId":{screen},"floorCents":{floor},"category":{category},"site":"ignored"}}"#
                );
                with_body("POST", "/bid", "", &body)
            }
            Self::Kv => {
                let path = format!("/kv/session-{}", rng.below(1000));
                // A key that nobody has written yet would be a 404, so the first write comes from `warm_up`.
                if rng.below(5) == 0 {
                    with_body("PUT", &path, "", &format!(r#"{{"value":"state-{}"}}"#, rng.next_u32()))
                } else {
                    get(&path, "")
                }
            }
        }
    }

    /// Requests to send once before measuring.
    pub fn warm_up(self) -> Vec<Vec<u8>> {
        match self {
            Self::Kv => {
                (0..1000).map(|key| with_body("PUT", &format!("/kv/session-{key}"), "", r#"{"value":"new"}"#)).collect()
            }
            _ => vec![],
        }
    }

    pub fn accepts(self, status: u16) -> bool {
        // An order may find its market resolved or its user broke; the seed avoids both.
        status == 200 || status == 201
    }
}

fn get(path: &str, headers: &str) -> Vec<u8> {
    format!("GET {path} HTTP/1.1\r\nhost: bench\r\n{headers}\r\n").into_bytes()
}

fn with_body(method: &str, path: &str, headers: &str, body: &str) -> Vec<u8> {
    let length = body.len();
    format!(
        "{method} {path} HTTP/1.1\r\nhost: bench\r\n{headers}content-type: application/json\r\ncontent-length: {length}\r\n\r\n{body}"
    )
    .into_bytes()
}

fn bearer(user_id: u32) -> String {
    let id = user_id.to_string();
    let mut mac = Hmac::<Sha256>::new_from_slice(b"secret").expect("HMAC takes a key of any length");
    mac.update(id.as_bytes());
    format!("authorization: Bearer {id}.{}\r\n", hex::encode(mac.finalize().into_bytes()))
}
