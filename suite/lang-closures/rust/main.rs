use lib::{Hash, Rng, run};

const CHAINS: usize = 500;
const PRICES: usize = 2000;

/// From a price to a price, in cents.
type Rule = Box<dyn FnMut(f64) -> f64>;

struct Chain {
    rule: Rule,
    total: f64,
}

fn scale(factor: f64) -> Rule {
    Box::new(move |price| price * factor)
}

fn add(amount: f64) -> Rule {
    Box::new(move |price| price + amount)
}

fn clamp(low: f64, high: f64) -> Rule {
    Box::new(move |price| price.clamp(low, high))
}

fn round_to(step: f64) -> Rule {
    Box::new(move |price| (price / step + 0.5).floor() * step)
}

fn when(threshold: f64, mut above: Rule, mut below: Rule) -> Rule {
    Box::new(move |price| if price >= threshold { above(price) } else { below(price) })
}

fn every_nth(n: u32, mut rule: Rule) -> Rule {
    let mut calls = 0;
    Box::new(move |price| {
        calls += 1;
        if calls % n == 0 { rule(price) } else { price }
    })
}

/// Pulls each price towards the mean of all it has seen.
fn towards_mean(weight: f64) -> Rule {
    let mut count = 0.0;
    let mut mean = 0.0;
    Box::new(move |price| {
        count += 1.0;
        mean += (price - mean) / count;
        price + (mean - price) * weight
    })
}

fn compose(mut first: Rule, mut second: Rule) -> Rule {
    Box::new(move |price| second(first(price)))
}

fn draw_simple_rule(rng: &mut Rng) -> Rule {
    match rng.below(4) {
        0 => scale(0.8 + rng.float() * 0.4),
        1 => add((rng.float() - 0.4) * 200.0),
        2 => {
            let low = 50.0 + rng.float() * 400.0;
            clamp(low, low + 200.0 + rng.float() * 1500.0)
        }
        _ => round_to(f64::from(5 * (1 + rng.below(10)))),
    }
}

fn draw_rule(rng: &mut Rng) -> Rule {
    match rng.below(8) {
        4 | 5 => when(200.0 + rng.float() * 1200.0, draw_simple_rule(rng), draw_simple_rule(rng)),
        6 => every_nth(2 + rng.below(9), draw_simple_rule(rng)),
        7 => towards_mean(rng.float() * 0.5),
        _ => draw_simple_rule(rng),
    }
}

fn draw_chain(rng: &mut Rng) -> Rule {
    let length = 3 + rng.below(6);
    let first = draw_rule(rng);
    (1..length).fold(first, |chain, _| compose(chain, draw_rule(rng)))
}

fn main() {
    run(|i| {
        let mut rng = Rng::new(i);
        let mut chains: Vec<Chain> = (0..CHAINS).map(|_| Chain { rule: draw_chain(&mut rng), total: 0.0 }).collect();
        for _ in 0..PRICES {
            let price = 50.0 + rng.float() * 1950.0;
            for chain in &mut chains {
                chain.total += (chain.rule)(price);
            }
        }
        let mut hash = Hash::default();
        for chain in &chains {
            hash.add_float(chain.total);
        }
        hash.value()
    });
}
