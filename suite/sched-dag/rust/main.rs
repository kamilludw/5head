use std::cmp::Reverse;
use std::collections::{BinaryHeap, HashSet};

use lib::{Hash, Rng, run};

const GRAPHS: usize = 4;
const JOBS: usize = 3_000;
const WORKERS: usize = 16;
const FAILURES: u32 = 12;
const LONGEST_JOB: u32 = 60;
const REACH: usize = 200;
const COOL_DOWN: u32 = 5;

struct Job {
    duration: u32,
    dependencies: Vec<usize>,
    successors: Vec<usize>,
}

fn draw_jobs(rng: &mut Rng) -> Vec<Job> {
    let mut jobs: Vec<Job> = (0..JOBS)
        .map(|_| Job { duration: 1 + rng.below(LONGEST_JOB), dependencies: Vec::new(), successors: Vec::new() })
        .collect();
    let mut order: Vec<usize> = (0..JOBS).collect();
    for k in (1..JOBS).rev() {
        order.swap(k, rng.below(k as u32 + 1) as usize);
    }
    for k in 1..JOBS {
        let id = order[k];
        for _ in 0..rng.below(5) {
            let dependency = order[k - 1 - rng.below(k.min(REACH) as u32) as usize];
            if jobs[id].dependencies.contains(&dependency) {
                continue;
            }
            jobs[id].dependencies.push(dependency);
            jobs[dependency].successors.push(id);
        }
    }
    jobs
}

fn topological_order(jobs: &[Job]) -> Vec<usize> {
    let mut missing: Vec<usize> = jobs.iter().map(|job| job.dependencies.len()).collect();
    let mut order: Vec<usize> = (0..jobs.len()).filter(|&id| missing[id] == 0).collect();
    // The queue is the part of `order` that this loop has not reached.
    let mut next = 0;
    while next < order.len() {
        for &successor in &jobs[order[next]].successors {
            missing[successor] -= 1;
            if missing[successor] == 0 {
                order.push(successor);
            }
        }
        next += 1;
    }
    order
}

/// For each job, the longest path from its start to the end of the graph.
fn rank_jobs(jobs: &[Job]) -> Vec<u32> {
    let mut ranks = vec![0; jobs.len()];
    for id in topological_order(jobs).into_iter().rev() {
        let longest = jobs[id].successors.iter().map(|&successor| ranks[successor]).max();
        ranks[id] = jobs[id].duration + longest.unwrap_or(0);
    }
    ranks
}

fn critical_path(jobs: &[Job], ranks: &[u32]) -> Vec<usize> {
    let by_rank = |&id: &usize| (Reverse(ranks[id]), id);
    let mut path = Vec::new();
    let mut next = (0..jobs.len()).min_by_key(by_rank);
    while let Some(id) = next {
        path.push(id);
        next = jobs[id].successors.iter().copied().min_by_key(by_rank);
    }
    path
}

#[derive(Clone, Copy, Default)]
struct Placement {
    worker: usize,
    start: u32,
    end: u32,
}

struct Slot {
    start: u32,
    end: u32,
    /// `None` for the lost run of a job that failed.
    job: Option<usize>,
}

struct Plan<'a> {
    jobs: &'a [Job],
    ranks: &'a [u32],
    /// Where each job runs.
    placements: Vec<Placement>,
    /// The slots of each worker, by time.
    timelines: Vec<Vec<Slot>>,
}

impl<'a> Plan<'a> {
    fn new(jobs: &'a [Job], ranks: &'a [u32]) -> Self {
        let placements = vec![Placement::default(); jobs.len()];
        let mut plan = Self { jobs, ranks, placements, timelines: (0..WORKERS).map(|_| Vec::new()).collect() };
        plan.schedule_all();
        plan
    }

    fn length(&self) -> u32 {
        self.placements.iter().map(|placement| placement.end).max().unwrap_or(0)
    }

    fn schedule_all(&mut self) {
        let jobs = self.jobs;
        let mut missing: Vec<usize> = jobs.iter().map(|job| job.dependencies.len()).collect();
        let by_rank = |id: usize| (self.ranks[id], Reverse(id));
        let mut ready: BinaryHeap<(u32, Reverse<usize>)> =
            (0..jobs.len()).filter(|&id| missing[id] == 0).map(by_rank).collect();
        let mut running = BinaryHeap::new();
        let mut free: BinaryHeap<Reverse<usize>> = (0..WORKERS).map(Reverse).collect();
        let mut now = 0;
        loop {
            while !ready.is_empty()
                && let Some(Reverse(worker)) = free.pop()
                && let Some((_, Reverse(id))) = ready.pop()
            {
                let end = now + jobs[id].duration;
                self.timelines[worker].push(Slot { start: now, end, job: Some(id) });
                self.placements[id] = Placement { worker, start: now, end };
                running.push(Reverse((end, worker, id)));
            }
            let Some(&Reverse((end, ..))) = running.peek() else { return };
            now = end;
            while let Some(&Reverse((end, worker, id))) = running.peek()
                && end == now
            {
                running.pop();
                free.push(Reverse(worker));
                for &successor in &jobs[id].successors {
                    missing[successor] -= 1;
                    if missing[successor] == 0 {
                        ready.push(by_rank(successor));
                    }
                }
            }
        }
    }

    /// Fails what the worker runs now. Returns the jobs that were planned again; the one that failed is the first.
    fn fail(&mut self, worker: usize, now: u32) -> Vec<usize> {
        let running = self.timelines[worker].iter_mut().find(|slot| slot.start <= now && now < slot.end);
        let Some((slot, failed)) = running.and_then(|slot| slot.job.take().map(|job| (slot, job))) else {
            return Vec::new();
        };
        slot.end = now;
        let affected = self.with_dependants(failed);
        let leaves: HashSet<usize> = affected.iter().copied().collect();
        for slots in &mut self.timelines {
            slots.retain(|slot| slot.job.is_none_or(|job| !leaves.contains(&job)));
        }
        // A job ranks above all that depends on it, so its own dependencies are always placed first.
        let mut by_rank = affected.clone();
        by_rank.sort_unstable_by_key(|&id| (Reverse(self.ranks[id]), id));
        for id in by_rank {
            self.place_in_gap(id, if id == failed { now + COOL_DOWN } else { now });
        }
        affected
    }

    fn with_dependants(&self, id: usize) -> Vec<usize> {
        let mut found = vec![id];
        let mut seen = HashSet::from([id]);
        let mut next = 0;
        while next < found.len() {
            for &successor in &self.jobs[found[next]].successors {
                if seen.insert(successor) {
                    found.push(successor);
                }
            }
            next += 1;
        }
        found
    }

    fn place_in_gap(&mut self, id: usize, not_before: u32) {
        let Job { duration, dependencies, .. } = &self.jobs[id];
        let earliest = dependencies.iter().map(|&d| self.placements[d].end).fold(not_before, u32::max);
        let gaps = self.timelines.iter().enumerate().map(|(worker, slots)| {
            let mut start = earliest;
            let mut at = slots.partition_point(|slot| slot.end <= earliest);
            while at < slots.len() && slots[at].start < start + duration {
                start = slots[at].end;
                at += 1;
            }
            (start, worker, at)
        });
        let (start, worker, at) = gaps.min().expect("there are workers");
        let end = start + duration;
        self.timelines[worker].insert(at, Slot { start, end, job: Some(id) });
        self.placements[id] = Placement { worker, start, end };
    }

    fn hash_placements(&self, hash: &mut Hash) {
        for placement in &self.placements {
            hash.add(placement.worker as u32);
            hash.add(placement.start);
        }
    }
}

fn main() {
    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        for _ in 0..GRAPHS {
            let jobs = draw_jobs(&mut rng);
            let ranks = rank_jobs(&jobs);
            let path = critical_path(&jobs, &ranks);
            hash.add(ranks[path[0]]);
            for id in path {
                hash.add(id as u32);
            }

            let mut plan = Plan::new(&jobs, &ranks);
            let first_length = plan.length();
            hash.add(first_length);
            plan.hash_placements(&mut hash);
            let mut now = 0;
            for _ in 0..FAILURES {
                now += 1 + rng.below(first_length / FAILURES);
                let replanned = plan.fail(rng.below(WORKERS as u32) as usize, now);
                hash.add(replanned.len() as u32);
                if replanned.is_empty() {
                    continue;
                }
                hash.add(replanned[0] as u32);
                hash.add(plan.length());
            }
            plan.hash_placements(&mut hash);
        }
        hash.value()
    });
}
