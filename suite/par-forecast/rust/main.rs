use std::thread;

use lib::pool::{Screen, make_pool};
use lib::{Hash, Rng, run};

const SCREENS: usize = 20_000;
const HISTORY_DAYS: usize = 168;
const WINDOW_DAYS: usize = 112;
const FORECAST_DAYS: usize = 14;
const THREADS: usize = 4;
const TREND_SMOOTHING: f64 = 0.02;
const WEEKDAYS: [i64; 7] = [95, 100, 100, 105, 120, 110, 70];
const SMOOTHING_PAIRS: [Smoothing; 6] = [
    Smoothing { alpha: 0.1, gamma: 0.1 },
    Smoothing { alpha: 0.1, gamma: 0.3 },
    Smoothing { alpha: 0.3, gamma: 0.1 },
    Smoothing { alpha: 0.3, gamma: 0.3 },
    Smoothing { alpha: 0.5, gamma: 0.1 },
    Smoothing { alpha: 0.5, gamma: 0.3 },
];

struct Smoothing {
    alpha: f64,
    gamma: f64,
}

struct Model {
    level: f64,
    trend: f64,
    season: [f64; 7],
    days: usize,
}

fn mean(values: &[i32]) -> f64 {
    values.iter().map(|&value| f64::from(value)).sum::<f64>() / values.len() as f64
}

impl Model {
    fn fit(values: &[i32], &Smoothing { alpha, gamma }: &Smoothing) -> Self {
        let mut level = mean(&values[..7]);
        let mut trend = (mean(&values[7..14]) - level) / 7.0;
        let mut season: [f64; 7] = std::array::from_fn(|day| f64::from(values[day]) - level);
        for (day, &value) in values.iter().enumerate().skip(7) {
            let value = f64::from(value);
            let seasonal = season[day % 7];
            let before = level;
            level = alpha * (value - seasonal) + (1.0 - alpha) * (before + trend);
            trend = TREND_SMOOTHING * (level - before) + (1.0 - TREND_SMOOTHING) * trend;
            season[day % 7] = gamma * (value - level) + (1.0 - gamma) * seasonal;
        }
        Self { level, trend, season, days: values.len() }
    }

    /// `ahead` is 0 for the first day after the ones the model was fitted to.
    fn predict(&self, ahead: usize) -> f64 {
        self.level + (ahead + 1) as f64 * self.trend + self.season[(self.days + ahead) % 7]
    }
}

fn test_error(window: &[i32], smoothing: &Smoothing) -> f64 {
    let (past, test) = window.split_at(WINDOW_DAYS - FORECAST_DAYS);
    let model = Model::fit(past, smoothing);
    let mut error = 0.0;
    for (ahead, &value) in test.iter().enumerate() {
        error += (f64::from(value) - model.predict(ahead)).abs();
    }
    error
}

/// Fills `forecast` and returns the index of the smoothing pair it used.
fn forecast_screen(window: &[i32], forecast: &mut [i32]) -> usize {
    let mut winner = 0;
    let mut lowest = f64::INFINITY;
    for (i, smoothing) in SMOOTHING_PAIRS.iter().enumerate() {
        let error = test_error(window, smoothing);
        if error < lowest {
            winner = i;
            lowest = error;
        }
    }
    let model = Model::fit(window, &SMOOTHING_PAIRS[winner]);
    for (ahead, value) in forecast.iter_mut().enumerate() {
        *value = (model.predict(ahead) + 0.5).floor().max(0.0) as i32;
    }
    winner
}

/// `HISTORY_DAYS` values per screen.
fn make_history(pool: &[Screen]) -> Vec<i32> {
    let mut history = Vec::with_capacity(pool.len() * HISTORY_DAYS);
    for screen in pool {
        let mut rng = Rng::new(screen.id);
        let growth = i64::from(rng.below(5)) - 2;
        for day in 0..HISTORY_DAYS {
            let noise = i64::from(80 + rng.below(41));
            let trend = 1000 + growth * day as i64;
            let scaled = i64::from(screen.weekly_impressions) * WEEKDAYS[day % 7] * trend * noise;
            history.push((scaled / 70_000_000) as i32);
        }
    }
    history
}

fn main() {
    let history = make_history(&make_pool(SCREENS as u32, 1));
    let mut forecasts = vec![0; SCREENS * FORECAST_DAYS];
    let mut winners = vec![0; SCREENS];

    run(|i| {
        let start_day = i as usize % (HISTORY_DAYS - WINDOW_DAYS);
        let share = SCREENS / THREADS;
        thread::scope(|scope| {
            let histories = history.chunks(share * HISTORY_DAYS);
            let results = forecasts.chunks_mut(share * FORECAST_DAYS).zip(winners.chunks_mut(share));
            for (history, (forecasts, winners)) in histories.zip(results) {
                scope.spawn(move || {
                    let screens = history.chunks(HISTORY_DAYS).zip(forecasts.chunks_mut(FORECAST_DAYS));
                    for ((days, forecast), winner) in screens.zip(winners) {
                        *winner = forecast_screen(&days[start_day..start_day + WINDOW_DAYS], forecast);
                    }
                });
            }
        });

        let mut hash = Hash::default();
        for &forecast in &forecasts {
            hash.add(forecast as u32);
        }
        for &winner in &winners {
            hash.add(winner as u32);
        }
        hash.value()
    });
}
