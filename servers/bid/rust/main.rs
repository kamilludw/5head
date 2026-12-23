use std::env;
use std::error::Error;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use axum::extract::State;
use axum::extract::rejection::JsonRejection;
use axum::routing::post;
use axum::{Json, Router};
use futures_util::future::join_all;
use reqwest::{Client, StatusCode};
use serde::{Deserialize, Serialize};
use tokio::time::{Instant, timeout_at};

const FAILURES_TO_OPEN: u32 = 10;
const OPEN_FOR: Duration = Duration::from_secs(1);

#[derive(Default)]
struct Breaker {
    failures: u32,
    open_until: Option<Instant>,
}

impl Breaker {
    fn allows(&self, now: Instant) -> bool {
        self.open_until.is_none_or(|until| now >= until)
    }

    fn record(&mut self, succeeded: bool, now: Instant) {
        if succeeded {
            self.failures = 0;
            return;
        }
        self.failures += 1;
        if self.failures >= FAILURES_TO_OPEN {
            self.open_until = Some(now + OPEN_FOR);
        }
    }
}

struct Dsp {
    index: usize,
    url: String,
    breaker: Mutex<Breaker>,
}

struct Exchange {
    client: Client,
    deadline: Duration,
    dsps: Vec<Dsp>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct BidRequest {
    id: String,
    screen_id: i64,
    floor_cents: i64,
    category: i64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Answer {
    price_cents: i64,
    ad_id: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Bid {
    dsp: usize,
    ad_id: String,
    price_cents: i64,
}

enum Outcome {
    Bid(Bid),
    NoBid,
    Failure,
}

#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
struct Settlement {
    id: String,
    winner: Option<Bid>,
    bids: u32,
    no_bids: u32,
    failures: u32,
    skipped: usize,
}

impl Dsp {
    async fn ask(&self, client: &Client, request: &BidRequest, deadline: Instant) -> Outcome {
        let answer = timeout_at(deadline, self.call(client, request)).await;
        let outcome = answer.unwrap_or(Ok(Outcome::Failure)).unwrap_or(Outcome::Failure);
        let succeeded = !matches!(outcome, Outcome::Failure);
        self.breaker.lock().expect("no holder panics").record(succeeded, Instant::now());
        outcome
    }

    async fn call(&self, client: &Client, request: &BidRequest) -> reqwest::Result<Outcome> {
        let response = client.post(&self.url).json(request).send().await?;
        if response.status() == StatusCode::NO_CONTENT {
            return Ok(Outcome::NoBid);
        }
        if response.status() != StatusCode::OK {
            // Reading the body to the end lets the connection be reused.
            response.bytes().await?;
            return Ok(Outcome::Failure);
        }
        let Answer { price_cents, ad_id } = response.json().await?;
        if price_cents < request.floor_cents {
            return Ok(Outcome::NoBid);
        }
        Ok(Outcome::Bid(Bid { dsp: self.index, ad_id, price_cents }))
    }
}

async fn handle_bid(
    State(exchange): State<Arc<Exchange>>,
    body: Result<Json<BidRequest>, JsonRejection>,
) -> Result<Json<Settlement>, web::Error> {
    let Json(request) = body?;
    let now = Instant::now();
    let deadline = now + exchange.deadline;
    let open: Vec<&Dsp> =
        exchange.dsps.iter().filter(|dsp| dsp.breaker.lock().expect("no holder panics").allows(now)).collect();
    let outcomes = join_all(open.iter().map(|dsp| dsp.ask(&exchange.client, &request, deadline))).await;
    let skipped = exchange.dsps.len() - open.len();
    let settlement = settle(outcomes, request.floor_cents);
    Ok(Json(Settlement { id: request.id, skipped, ..settlement }))
}

fn settle(outcomes: Vec<Outcome>, floor_cents: i64) -> Settlement {
    let mut settlement = Settlement::default();
    let mut second = floor_cents;
    for outcome in outcomes {
        let bid = match outcome {
            Outcome::NoBid => {
                settlement.no_bids += 1;
                continue;
            }
            Outcome::Failure => {
                settlement.failures += 1;
                continue;
            }
            Outcome::Bid(bid) => bid,
        };
        settlement.bids += 1;
        match &settlement.winner {
            Some(best) if bid.price_cents <= best.price_cents => second = second.max(bid.price_cents),
            best => {
                second = best.as_ref().map_or(second, |best| best.price_cents);
                settlement.winner = Some(bid);
            }
        }
    }
    if let Some(winner) = &mut settlement.winner {
        winner.price_cents = second;
    }
    settlement
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn Error>> {
    let deadline_ms = env::var("DEADLINE_MS").map_or(Ok(50), |ms| ms.parse())?;
    let urls = env::var("DSPS").unwrap_or_default();
    let dsps = urls.split(',').filter(|url| !url.is_empty()).enumerate();
    let exchange = Exchange {
        client: Client::new(),
        deadline: Duration::from_millis(deadline_ms),
        dsps: dsps.map(|(index, url)| Dsp { index, url: url.into(), breaker: Mutex::default() }).collect(),
    };
    web::serve(Router::new().route("/bid", post(handle_bid)).with_state(Arc::new(exchange))).await?;
    Ok(())
}
