use std::time::Duration;

use serde_json::{Value, json};
use tokio::time::Instant;

use crate::Result;
use crate::http::Connection;
use crate::rng::Rng;
use crate::scenario::Scenario;

const TIMELINE_STEP: Duration = Duration::from_millis(100);

#[derive(Default)]
struct Tally {
    latencies_us: Vec<u32>,
    timeline: Vec<u64>,
    errors: u64,
    last_error: Option<String>,
    /// Sums of the counters in a `bid` answer: winners, bids, no-bids, failures, skipped.
    bid_counters: [u64; 5],
}

/// Without a `rate` every connection sends its next request as soon as it has the last answer (closed loop). With one,
/// requests are due at fixed times, spread over the connections, whether or not the server keeps up.
pub async fn run(addr: &str, scenario: Scenario, connections: u32, seconds: u64, rate: Option<u32>) -> Result<()> {
    let mut first = connect(addr).await?;
    for request in scenario.warm_up() {
        first.send(&request).await?;
    }
    // One after the other and before the clock starts: a burst would overflow some servers' accept queues.
    let mut open = vec![first];
    while open.len() < connections as usize {
        open.push(connect(addr).await?);
    }
    let start = Instant::now();
    let end = start + Duration::from_secs(seconds);
    let clients: Vec<_> = (0..connections)
        .zip(open)
        .map(|(seed, connection)| {
            let pace = rate.map(|rate| Pace {
                due: start + Duration::from_secs(1) * seed / rate,
                interval: Duration::from_secs(1) * connections / rate,
            });
            tokio::spawn(client(connection, addr.to_owned(), scenario, seed, pace, start, end))
        })
        .collect();
    let mut total = Tally::default();
    for client in clients {
        let tally = client.await?;
        total.latencies_us.extend(tally.latencies_us);
        total.errors += tally.errors;
        total.last_error = total.last_error.or(tally.last_error);
        total.timeline.resize(total.timeline.len().max(tally.timeline.len()), 0);
        for (sum, n) in total.timeline.iter_mut().zip(&tally.timeline) {
            *sum += n;
        }
        for (sum, n) in total.bid_counters.iter_mut().zip(tally.bid_counters) {
            *sum += n;
        }
    }
    println!("{}", report(total, start.elapsed()));
    Ok(())
}

fn report(mut total: Tally, elapsed: Duration) -> Value {
    total.latencies_us.sort_unstable();
    let requests = total.latencies_us.len();
    let at = |q: f64| total.latencies_us.get((requests as f64 * q) as usize).or(total.latencies_us.last());
    json!({
        "requests": requests,
        "errors": total.errors,
        "lastError": total.last_error,
        "seconds": elapsed.as_secs_f64(),
        "rps": requests as f64 / elapsed.as_secs_f64(),
        "latencyUs": { "p50": at(0.5), "p90": at(0.9), "p99": at(0.99), "p999": at(0.999), "max": at(1.0) },
        "timeline": total.timeline,
        "bidCounters": total.bid_counters,
    })
}

/// Retries for a while, so that load can start the moment a server comes up.
async fn connect(addr: &str) -> Result<Connection> {
    let give_up = Instant::now() + Duration::from_secs(20);
    loop {
        match Connection::open(addr).await {
            Ok(connection) => return Ok(connection),
            Err(error) if Instant::now() > give_up => return Err(error.into()),
            Err(_) => tokio::time::sleep(Duration::from_millis(1)).await,
        }
    }
}

struct Pace {
    due: Instant,
    interval: Duration,
}

impl Pace {
    /// Waits for the next request's turn and returns when it counts as sent: on time, or when it was due if the answer
    /// before it came too late.
    async fn next(&mut self) -> Instant {
        let due = self.due;
        self.due += self.interval;
        if Instant::now() > due {
            return due;
        }
        tokio::time::sleep_until(due).await;
        Instant::now()
    }
}

async fn client(
    connection: Connection,
    addr: String,
    scenario: Scenario,
    seed: u32,
    mut pace: Option<Pace>,
    start: Instant,
    end: Instant,
) -> Tally {
    let mut rng = Rng::new(seed);
    let mut tally = Tally::default();
    let mut connection = Some(connection);
    while Instant::now() < end {
        let request = scenario.next_request(&mut rng);
        let sent = match &mut pace {
            Some(pace) => pace.next().await,
            None => Instant::now(),
        };
        let mut open = match connection.take() {
            Some(open) => open,
            None => match Connection::open(&addr).await {
                Ok(open) => open,
                Err(error) => {
                    tally.fail(error.to_string());
                    tokio::time::sleep(Duration::from_millis(5)).await;
                    continue;
                }
            },
        };
        match open.send(&request).await {
            Ok(response) if scenario.accepts(response.status) => {
                tally.succeed(sent - start, sent.elapsed());
                if matches!(scenario, Scenario::Bid) {
                    tally.count_bids(&response.body);
                }
                connection = Some(open);
            }
            Ok(response) => {
                tally.fail(format!("{}: {}", response.status, String::from_utf8_lossy(&response.body)));
                connection = Some(open);
            }
            Err(error) => tally.fail(error.to_string()),
        }
    }
    tally
}

impl Tally {
    fn succeed(&mut self, sent_at: Duration, latency: Duration) {
        self.latencies_us.push(latency.as_micros() as u32);
        let step = ((sent_at + latency).as_millis() / TIMELINE_STEP.as_millis()) as usize;
        if self.timeline.len() <= step {
            self.timeline.resize(step + 1, 0);
        }
        self.timeline[step] += 1;
    }

    fn fail(&mut self, error: String) {
        self.errors += 1;
        self.last_error = Some(error);
    }

    fn count_bids(&mut self, body: &[u8]) {
        let Ok(answer) = serde_json::from_slice::<Value>(body) else {
            self.fail("the bid answer is not JSON".into());
            return;
        };
        self.bid_counters[0] += u64::from(!answer["winner"].is_null());
        for (sum, field) in self.bid_counters[1..].iter_mut().zip(["bids", "noBids", "failures", "skipped"]) {
            *sum += answer[field].as_u64().unwrap_or(0);
        }
    }
}
