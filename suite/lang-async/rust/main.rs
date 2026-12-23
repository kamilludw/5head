use std::sync::Arc;

use lib::{Hash, Rng, run};
use tokio::runtime;
use tokio::sync::{Mutex, Semaphore, mpsc};
use tokio::task::{JoinHandle, yield_now};

const SCREENS: u32 = 10_000;
const PERMITS: usize = 64;
const QUEUE_CAPACITY: usize = 128;
const COLLECTORS: usize = 16;
const PARTS: u32 = 4;

struct Report {
    screen: u32,
    state: u32,
}

struct Outcome {
    screen: u32,
    value: u32,
}

fn mix(a: u32, b: u32) -> u32 {
    let x = (a ^ b).wrapping_mul(0x9e37_79b1);
    x ^ (x >> 15)
}

async fn step(state: u32, word: u32) -> u32 {
    yield_now().await;
    mix(state, word)
}

async fn join<T>(task: JoinHandle<T>) -> T {
    task.await.expect("no task panics")
}

async fn probe(base: u32, screen: u32, permits: Arc<Semaphore>, queue: mpsc::Sender<Report>) {
    let permit = permits.acquire().await.expect("the semaphore is never closed");
    let mut state = mix(base, screen);
    for n in 0..3 + state % 4 {
        state = step(state, n).await;
    }
    drop(permit);
    queue.send(Report { screen, state }).await.expect("the collectors outlive the probes");
}

async fn compute_part(state: u32, part: u32) -> u32 {
    let first = step(mix(state, part), 0).await;
    step(first, 1).await
}

async fn collect(queue: Arc<Mutex<mpsc::Receiver<Report>>>) -> Vec<Outcome> {
    let mut outcomes = Vec::new();
    loop {
        // A statement of its own, so that the lock is not held while the parts run.
        let report = queue.lock().await.recv().await;
        let Some(Report { screen, state }) = report else { return outcomes };
        let parts: Vec<_> = (0..PARTS).map(|part| tokio::spawn(compute_part(state, part))).collect();
        let mut value = state;
        for part in parts {
            value = mix(value, join(part).await);
        }
        outcomes.push(Outcome { screen, value });
    }
}

async fn iterate(i: u32) -> u32 {
    let base = Rng::new(i).next_u32();
    let permits = Arc::new(Semaphore::new(PERMITS));
    let (sender, receiver) = mpsc::channel(QUEUE_CAPACITY);
    let receiver = Arc::new(Mutex::new(receiver));
    let collectors: Vec<_> = (0..COLLECTORS).map(|_| tokio::spawn(collect(receiver.clone()))).collect();
    let probes: Vec<_> =
        (0..SCREENS).map(|screen| tokio::spawn(probe(base, screen, permits.clone(), sender.clone()))).collect();
    // The queue closes when the last probe drops its sender.
    drop(sender);
    for task in probes {
        join(task).await;
    }

    let mut values = vec![0; SCREENS as usize];
    for task in collectors {
        for Outcome { screen, value } in join(task).await {
            values[screen as usize] = value;
        }
    }
    let mut hash = Hash::default();
    for value in values {
        hash.add(value);
    }
    hash.value()
}

fn main() {
    let runtime = runtime::Builder::new_current_thread().build().expect("a runtime without I/O always starts");
    run(|i| runtime.block_on(iterate(i)));
}
