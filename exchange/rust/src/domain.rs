//! Pure rules of the market. No I/O; see spec/SPEC.md.

use std::cmp::Reverse;
use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Outcome {
    Yes,
    No,
}

impl Outcome {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Yes => "yes",
            Self::No => "no",
        }
    }

    pub fn opposite(self) -> Self {
        match self {
            Self::Yes => Self::No,
            Self::No => Self::Yes,
        }
    }
}

pub struct Maker {
    pub order_id: i32,
    pub user_id: i32,
    pub price: i32,
    pub remaining: i32,
}

pub struct Fill {
    pub maker: Maker,
    pub qty: i32,
    pub taker_price: i32,
}

pub struct Match {
    pub fills: Vec<Fill>,
    pub remaining: i32,
    pub spent: i32,
}

/// `makers` must be the crossing orders, best first.
pub fn match_order(price: i32, qty: i32, makers: impl IntoIterator<Item = Maker>) -> Match {
    let mut fills = Vec::new();
    let (mut remaining, mut spent) = (qty, 0);
    for maker in makers {
        if remaining == 0 {
            break;
        }
        let filled = remaining.min(maker.remaining);
        let taker_price = 100 - maker.price;
        fills.push(Fill { maker, qty: filled, taker_price });
        remaining -= filled;
        spent += filled * taker_price;
    }
    Match { fills, remaining, spent: spent + remaining * price }
}

pub struct Trade {
    pub yes_price: i32,
    pub qty: i32,
    pub maker_id: i32,
    pub taker_id: i32,
    pub taker_is_yes: bool,
    pub t: i32,
}

#[derive(Serialize)]
pub struct Candle {
    t: i32,
    o: i32,
    h: i32,
    l: i32,
    c: i32,
    v: i64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Trader {
    user_id: i32,
    volume: i64,
    pnl: i64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Analytics {
    trades: usize,
    last_price: Option<i32>,
    vwap_milli: i64,
    candles: Vec<Candle>,
    top_traders: Vec<Trader>,
}

/// `trades` must be oldest first.
pub fn analyse(trades: &[Trade], bucket: i32) -> Analytics {
    let mut candles: Vec<Candle> = Vec::new();
    let mut traders: HashMap<i32, Trader> = HashMap::new();
    let last_price = trades.last().map(|trade| trade.yes_price);
    let last = last_price.unwrap_or(0);
    let (mut notional, mut volume) = (0i64, 0i64);

    let mut add_trade = |user_id: i32, qty: i32, pnl: i32| {
        let trader = traders.entry(user_id).or_insert(Trader { user_id, volume: 0, pnl: 0 });
        trader.volume += i64::from(qty);
        trader.pnl += i64::from(pnl);
    };

    for trade in trades {
        let p = trade.yes_price;
        let t = trade.t - trade.t % bucket;
        if candles.last().is_none_or(|candle| candle.t != t) {
            candles.push(Candle { t, o: p, h: p, l: p, c: p, v: 0 });
        }
        if let Some(candle) = candles.last_mut() {
            candle.h = candle.h.max(p);
            candle.l = candle.l.min(p);
            candle.c = p;
            candle.v += i64::from(trade.qty);
        }
        notional += i64::from(p * trade.qty);
        volume += i64::from(trade.qty);

        let taker_pnl = if trade.taker_is_yes { last - p } else { p - last } * trade.qty;
        add_trade(trade.taker_id, trade.qty, taker_pnl);
        add_trade(trade.maker_id, trade.qty, -taker_pnl);
    }

    let mut top_traders: Vec<Trader> = traders.into_values().collect();
    top_traders.sort_unstable_by_key(|trader| (Reverse(trader.volume), trader.user_id));
    top_traders.truncate(10);
    let vwap_milli = if volume == 0 { 0 } else { 1000 * notional / volume };
    Analytics { trades: trades.len(), last_price, vwap_milli, candles, top_traders }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Simulation {
    paths: u32,
    steps: u32,
    yes: u32,
    no: u32,
    undecided: u32,
    mean_milli: u64,
    percentiles: [usize; 5],
}

pub fn simulate(start: i32, paths: u32, steps: u32, seed: u32) -> Simulation {
    let mut histogram = [0u32; 101];
    let mut s = seed ^ 0x9e37_79b9;
    if s == 0 {
        s = 1;
    }
    let (mut yes, mut no) = (0, 0);

    for _ in 0..paths {
        let mut p = f64::from(start);
        let mut absorbed = None;
        for _ in 0..steps {
            s ^= s << 13;
            s ^= s >> 17;
            s ^= s << 5;
            p += (f64::from(s) / 4_294_967_296.0 - 0.5) * 8.0;
            if p <= 0.0 {
                no += 1;
                absorbed = Some(0);
                break;
            }
            if p >= 100.0 {
                yes += 1;
                absorbed = Some(100);
                break;
            }
        }
        histogram[absorbed.unwrap_or(p.floor() as usize)] += 1;
    }

    let sum: u64 = histogram.iter().enumerate().map(|(i, &n)| i as u64 * u64::from(n)).sum();
    Simulation {
        paths,
        steps,
        yes,
        no,
        undecided: paths - yes - no,
        mean_milli: 1000 * sum / u64::from(paths),
        percentiles: [5, 25, 50, 75, 95].map(|q| percentile(&histogram, (paths * q).div_ceil(100))),
    }
}

fn percentile(histogram: &[u32; 101], rank: u32) -> usize {
    let mut seen = 0;
    for (i, n) in histogram.iter().enumerate() {
        seen += n;
        if seen >= rank {
            return i;
        }
    }
    100
}

/// Sums what each user is owed, by user id ascending, leaving out users owed nothing.
pub fn payouts(holdings: impl IntoIterator<Item = (i32, i64)>) -> BTreeMap<i32, i64> {
    let mut owed = BTreeMap::new();
    for (user_id, amount) in holdings {
        *owed.entry(user_id).or_insert(0) += amount;
    }
    owed.retain(|_, amount| *amount > 0);
    owed
}
