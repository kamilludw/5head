//! The measuring tool. It runs inside the 5head image and prints JSON lines; bench/run.ts drives it.

mod dsps;
mod hold;
mod http;
mod load;
mod memory;
mod process;
mod rng;
mod scenario;

use std::error::Error;

pub type Result<T> = std::result::Result<T, Box<dyn Error + Send + Sync>>;

const USAGE: &str = "usage:
  bench exec CMD...                                   run CMD once: wall, CPU, peak memory, stdout
  bench coldstart RUNS CMD...                         time from spawn to the first 200 from /healthz on PORT
  bench load ADDR SCENARIO CONNECTIONS SECONDS [RATE] HTTP load, closed-loop unless it has a rate per second
  bench dsps good|failing                             eight fake DSPs on port 9000, at /0 to /7
  bench hold ADDR ws|sse COUNT                        open COUNT connections, settle, heartbeat, broadcast
  bench memory                                        proportional memory of every other process in the container";

#[tokio::main]
async fn main() -> Result<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    match args.as_slice() {
        ["exec", command @ ..] if !command.is_empty() => process::exec(command),
        ["coldstart", runs, command @ ..] if !command.is_empty() => process::cold_start(runs.parse()?, command),
        ["load", addr, scenario, connections, seconds, rate @ ..] if rate.len() < 2 => {
            let rate = rate.first().map(|rate| rate.parse()).transpose()?;
            load::run(addr, scenario.parse()?, connections.parse()?, seconds.parse()?, rate).await
        }
        ["dsps", mode] => dsps::serve(mode.parse()?).await,
        ["hold", addr, kind, count] => hold::run(addr, kind.parse()?, count.parse()?).await,
        ["memory"] => memory::print(),
        _ => Err(USAGE.into()),
    }
}
