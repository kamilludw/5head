use lib::math::{exp, ln};
use lib::{Hash, Rng, run};

const TRAINING_ROWS: usize = 50_000;
const ROWS: usize = 60_000;
const EPOCHS: usize = 4;
const BINS: usize = 10;
const TAGS: u32 = 32;
const NUMERIC_FEATURES: u32 = 2;
/// Values per field: country, venue, hour, weekday, format, category, city, campaign, creative, screen.
const FIELD_SIZES: [u32; 10] = [12, 16, 24, 7, 5, 24, 120, 500, 2000, 10_000];
const FIELD_FEATURES: u32 = 12_708;
const FIRST_TAG: u32 = 1 + FIELD_FEATURES;
const FEATURES: u32 = FIRST_TAG + TAGS + NUMERIC_FEATURES;

fn sigmoid(x: f64) -> f64 {
    1.0 / (1.0 + exp(-x))
}

/// Row `r` has the entries `starts[r]..starts[r + 1]`.
struct SparseRows {
    starts: Vec<u32>,
    features: Vec<u32>,
    values: Vec<f64>,
    accepted: Vec<bool>,
}

impl SparseRows {
    fn generate() -> Self {
        let mut weight_rng = Rng::new(1);
        let hidden = Model {
            weights: (0..FEATURES)
                .map(|_| (weight_rng.float() + weight_rng.float() + weight_rng.float() - 1.5) * 1.2)
                .collect(),
        };
        let mut rng = Rng::new(2);
        let mut rows = Self { starts: vec![0], features: Vec::new(), values: Vec::new(), accepted: Vec::new() };
        for row in 0..ROWS {
            rows.draw_entries(&mut rng);
            rows.starts.push(rows.features.len() as u32);
            rows.accepted.push(rng.float() < hidden.predict(&rows, row));
        }
        rows
    }

    fn draw_entries(&mut self, rng: &mut Rng) {
        self.add(0, 1.0);
        let mut first = 1;
        for size in FIELD_SIZES {
            let u = rng.float();
            self.add(first + (u * u * f64::from(size)) as u32, 1.0);
            first += size;
        }
        let start = rng.below(TAGS);
        for k in 0..rng.below(5) {
            self.add(FIRST_TAG + (start + 7 * k) % TAGS, 1.0);
        }
        for n in 0..NUMERIC_FEATURES {
            self.add(FIRST_TAG + TAGS + n, rng.float() * 2.0 - 1.0);
        }
    }

    fn add(&mut self, feature: u32, value: f64) {
        self.features.push(feature);
        self.values.push(value);
    }

    /// The features of a row, each with its value.
    fn entries(&self, row: usize) -> impl Iterator<Item = (usize, f64)> {
        let range = self.starts[row] as usize..self.starts[row + 1] as usize;
        self.features[range.clone()].iter().zip(&self.values[range]).map(|(&feature, &value)| (feature as usize, value))
    }
}

struct Model {
    weights: Vec<f64>,
}

impl Model {
    fn predict(&self, rows: &SparseRows, row: usize) -> f64 {
        sigmoid(rows.entries(row).fold(0.0, |score, (feature, value)| score + self.weights[feature] * value))
    }

    fn learn(&mut self, rows: &SparseRows, row: usize, rate: f64, decay: f64) {
        let slope = self.predict(rows, row) - f64::from(rows.accepted[row]);
        for (feature, value) in rows.entries(row) {
            let weight = &mut self.weights[feature];
            *weight -= rate * (slope * value + decay * *weight);
        }
    }
}

fn shuffle(order: &mut [usize], rng: &mut Rng) {
    for k in (1..order.len()).rev() {
        order.swap(k, rng.below(k as u32 + 1) as usize);
    }
}

struct Evaluation {
    log_loss: f64,
    right: u32,
}

fn evaluate(model: &Model, rows: &SparseRows) -> Evaluation {
    let mut loss = 0.0;
    let mut right = 0;
    for row in TRAINING_ROWS..ROWS {
        let p = model.predict(rows, row);
        let accepted = rows.accepted[row];
        loss -= ln(if accepted { p } else { 1.0 - p }.max(1e-15));
        if (p >= 0.5) == accepted {
            right += 1;
        }
    }
    Evaluation { log_loss: loss / (ROWS - TRAINING_ROWS) as f64, right }
}

#[derive(Default)]
struct Bin {
    rows: u32,
    accepted: u32,
    predicted: f64,
}

fn calibrate(model: &Model, rows: &SparseRows) -> [Bin; BINS] {
    let mut bins: [Bin; BINS] = Default::default();
    for row in TRAINING_ROWS..ROWS {
        let p = model.predict(rows, row);
        let bin = &mut bins[((p * BINS as f64) as usize).min(BINS - 1)];
        bin.rows += 1;
        bin.accepted += u32::from(rows.accepted[row]);
        bin.predicted += p;
    }
    bins
}

fn main() {
    let rows = SparseRows::generate();

    run(|i| {
        let mut rng = Rng::new(i);
        let start_rate = 0.05 + rng.float() * 0.15;
        let decay = rng.float() * 0.001;
        let mut model = Model { weights: vec![0.0; FEATURES as usize] };
        let mut order: Vec<usize> = (0..TRAINING_ROWS).collect();
        let mut hash = Hash::default();
        let mut step = 0;
        for _ in 0..EPOCHS {
            shuffle(&mut order, &mut rng);
            for &row in &order {
                model.learn(&rows, row, start_rate / (1.0 + f64::from(step) / TRAINING_ROWS as f64), decay);
                step += 1;
            }
            let Evaluation { log_loss, right } = evaluate(&model, &rows);
            hash.add_float(log_loss);
            hash.add(right);
        }
        for bin in calibrate(&model, &rows) {
            hash.add(bin.rows);
            hash.add(bin.accepted);
            hash.add_float(bin.predicted);
        }
        for &weight in &model.weights {
            hash.add_float(weight);
        }
        hash.value()
    });
}
