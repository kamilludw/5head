use lib::math::ln;
use lib::pool::{Screen, make_pool};
use lib::{Hash, Rng, run};

const AUDIENCE: usize = 200_000;
const WORDS: usize = AUDIENCE / 32;
const REGISTER_BITS: u32 = 12;
const REGISTERS: usize = 1 << REGISTER_BITS;
const MAX_RANK: usize = 32 - REGISTER_BITS as usize + 1;
/// HyperLogLog's bias correction, `0.7213 / (1 + 1.079 / REGISTERS)`.
const ALPHA: f64 = 0.7211100396160289;
const TOP_FREQUENCY: usize = 10;

/// Who saw one screen: exactly, and as a sketch.
struct Panel {
    viewers: Vec<u32>,
    sketch: Vec<u8>,
}

/// The murmur3 finaliser.
fn mix(mut h: u32) -> u32 {
    h = (h ^ (h >> 16)).wrapping_mul(0x85eb_ca6b);
    h = (h ^ (h >> 13)).wrapping_mul(0xc2b2_ae35);
    h ^ (h >> 16)
}

impl Panel {
    fn new(screen: &Screen) -> Self {
        let mut rng = Rng::new(screen.id);
        let mut viewers = vec![0; WORDS];
        let mut sketch = vec![0; REGISTERS];
        for _ in 0..screen.weekly_impressions / 4 {
            let u = rng.float();
            let person = (u * u * AUDIENCE as f64) as u32;
            viewers[person as usize / 32] |= 1 << (person % 32);
            let hash = mix(person + 1);
            let register = &mut sketch[(hash >> (32 - REGISTER_BITS)) as usize];
            // The guard bit ends the run of zeros where the hash does.
            let rank = ((hash << REGISTER_BITS) | (1 << (REGISTER_BITS - 1))).leading_zeros() + 1;
            *register = (*register).max(rank as u8);
        }
        Self { viewers, sketch }
    }
}

/// The exact reach after each screen of the plan.
fn reach_curve(plan: &[&Panel]) -> Vec<u32> {
    let mut union = vec![0; WORDS];
    plan.iter()
        .map(|panel| {
            let mut reach = 0;
            for (seen, viewers) in union.iter_mut().zip(&panel.viewers) {
                *seen |= viewers;
                reach += seen.count_ones();
            }
            reach
        })
        .collect()
}

/// How many people saw the plan once, twice, and so on; the last entry is `TOP_FREQUENCY` or more.
fn frequencies(plan: &[&Panel]) -> Vec<u32> {
    let mut contacts = vec![0u8; AUDIENCE];
    for panel in plan {
        for (w, &viewers) in panel.viewers.iter().enumerate() {
            let mut word = viewers;
            while word != 0 {
                contacts[w * 32 + word.trailing_zeros() as usize] += 1;
                word &= word - 1;
            }
        }
    }
    let mut people = vec![0; TOP_FREQUENCY + 1];
    for n in contacts {
        people[usize::from(n).min(TOP_FREQUENCY)] += 1;
    }
    people.split_off(1)
}

fn estimate_reach(plan: &[&Panel], inverse_powers: &[f64]) -> f64 {
    let mut union = vec![0u8; REGISTERS];
    for panel in plan {
        for (highest, &rank) in union.iter_mut().zip(&panel.sketch) {
            *highest = (*highest).max(rank);
        }
    }
    let sum: f64 = union.iter().map(|&rank| inverse_powers[usize::from(rank)]).sum();
    let zeros = union.iter().filter(|&&rank| rank == 0).count();
    let m = REGISTERS as f64;
    let estimate = ALPHA * m * m / sum;
    if estimate <= 2.5 * m && zeros > 0 { m * ln(m / zeros as f64) } else { estimate }
}

fn draw_plan<'a>(rng: &mut Rng, panels: &'a [Panel]) -> Vec<&'a Panel> {
    let size = 6 + rng.below(15) as usize;
    let mut chosen = Vec::with_capacity(size);
    while chosen.len() < size {
        let screen = rng.below(panels.len() as u32) as usize;
        if !chosen.contains(&screen) {
            chosen.push(screen);
        }
    }
    chosen.into_iter().map(|screen| &panels[screen]).collect()
}

fn main() {
    let panels: Vec<Panel> = make_pool(400, 2).iter().map(Panel::new).collect();
    let inverse_powers: Vec<f64> = (0..=MAX_RANK).map(|rank| 1.0 / f64::from(1u32 << rank)).collect();

    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        for _ in 0..24 {
            let plan = draw_plan(&mut rng, &panels);
            for reach in reach_curve(&plan) {
                hash.add(reach);
            }
            for people in frequencies(&plan) {
                hash.add(people);
            }
            hash.add_float(estimate_reach(&plan, &inverse_powers));
        }
        hash.value()
    });
}
