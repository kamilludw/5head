use lib::math::{cos, ln};
use lib::pool::{Screen, hourly_impressions, make_pool};
use lib::{Hash, Rng, run};

const SCREENS: usize = 3000;
const PER_ITERATION: usize = 300;
const WEEK: usize = 168;
const HISTORY: usize = 6 * WEEK;
const TRAINING: usize = 5 * WEEK;

#[derive(Clone, Copy)]
struct Smoothing {
    alpha: f64,
    beta: f64,
    gamma: f64,
}

struct Model {
    level: f64,
    trend: f64,
    season: Vec<f64>,
}

struct Forecast {
    chosen: usize,
    error: f64,
    hours: Vec<f64>,
}

fn make_candidates() -> Vec<Smoothing> {
    let mut candidates = Vec::new();
    for alpha in [0.05, 0.2, 0.5] {
        for beta in [0.0, 0.01] {
            for gamma in [0.1, 0.4] {
                candidates.push(Smoothing { alpha, beta, gamma });
            }
        }
    }
    candidates
}

fn mean(values: &[f64]) -> f64 {
    values.iter().sum::<f64>() / values.len() as f64
}

impl Model {
    fn fit(history: &[f64], Smoothing { alpha, beta, gamma }: Smoothing) -> Self {
        let middle = (WEEK - 1) as f64 / 2.0;
        let first_mean = mean(&history[..WEEK]);
        let mut trend = (mean(&history[WEEK..2 * WEEK]) - first_mean) / WEEK as f64;
        let mut level = first_mean + trend * middle;
        let mut season: Vec<f64> = history[..WEEK]
            .iter()
            .enumerate()
            .map(|(hour, actual)| actual - (first_mean + trend * (hour as f64 - middle)))
            .collect();

        for (t, actual) in history.iter().enumerate().skip(WEEK) {
            let seasonal = &mut season[t % WEEK];
            let previous = level;
            level = alpha * (actual - *seasonal) + (1.0 - alpha) * (previous + trend);
            trend = beta * (level - previous) + (1.0 - beta) * trend;
            *seasonal = gamma * (actual - level) + (1.0 - gamma) * *seasonal;
        }
        Self { level, trend, season }
    }

    fn next_week(&self) -> Vec<f64> {
        self.season
            .iter()
            .enumerate()
            .map(|(hour, seasonal)| (self.level + (hour + 1) as f64 * self.trend + seasonal).max(0.0))
            .collect()
    }
}

fn mean_absolute_error(forecast: &[f64], actual: &[f64]) -> f64 {
    let sum: f64 = forecast.iter().zip(actual).map(|(f, a)| (f - a).abs()).sum();
    sum / forecast.len() as f64
}

fn forecast(history: &[f64], candidates: &[Smoothing]) -> Forecast {
    let (training, holdout) = history.split_at(TRAINING);
    let mut chosen = 0;
    let mut error = f64::INFINITY;
    for (i, &candidate) in candidates.iter().enumerate() {
        let candidate_error = mean_absolute_error(&Model::fit(training, candidate).next_week(), holdout);
        if candidate_error < error {
            chosen = i;
            error = candidate_error;
        }
    }
    Forecast { chosen, error, hours: Model::fit(history, candidates[chosen]).next_week() }
}

fn draw_normal(rng: &mut Rng) -> f64 {
    let radius = (-2.0 * ln(1.0 - rng.float())).sqrt();
    radius * cos(std::f64::consts::TAU * rng.float())
}

fn draw_history(screen: &Screen) -> Vec<f64> {
    let mut rng = Rng::new(10_000 + screen.id);
    let growth = (rng.float() - 0.3) * 0.05;
    let noise = 0.05 + rng.float() * 0.25;
    let hourly = hourly_impressions(screen);
    let mut history = vec![0.0; HISTORY];
    for (t, slot) in history.iter_mut().enumerate() {
        let usual = hourly[t % WEEK];
        if usual == 0 {
            continue;
        }
        let impressions =
            f64::from(usual) * (1.0 + growth * t as f64 / WEEK as f64) * (1.0 + noise * draw_normal(&mut rng));
        *slot = (impressions + 0.5).floor().max(0.0);
    }
    if rng.below(4) == 0 {
        let hours = 1 + rng.below(24) as usize;
        let start = rng.below(HISTORY as u32) as usize;
        history[start..HISTORY.min(start + hours)].fill(0.0);
    }
    history
}

fn main() {
    let histories: Vec<f64> = make_pool(SCREENS as u32, 6).iter().flat_map(draw_history).collect();
    let candidates = make_candidates();

    run(|i| {
        let mut hash = Hash::default();
        let first = Rng::new(i).below(SCREENS as u32) as usize;
        for n in 0..PER_ITERATION {
            let screen = (first + n * 7) % SCREENS;
            let Forecast { chosen, error, hours } =
                forecast(&histories[screen * HISTORY..(screen + 1) * HISTORY], &candidates);
            hash.add(chosen as u32);
            hash.add_float(error);
            for impressions in hours {
                hash.add_float(impressions);
            }
        }
        hash.value()
    });
}
