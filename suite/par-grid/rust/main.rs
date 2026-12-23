use std::mem;
use std::thread;

use lib::{Hash, Rng, run};

const WIDTH: usize = 1_280;
const HEIGHT: usize = 1_024;
const STEPS: usize = 40;
const THREADS: usize = 4;
const BAND_ROWS: usize = HEIGHT / THREADS;
const PLATES: usize = 64;
const LARGEST_PLATE: usize = 80;
const AMBIENT: f64 = 20.0;
const SAMPLE_EVERY: usize = 101;

/// A rectangle that starts out hotter than the rest.
struct Plate {
    left: usize,
    top: usize,
    width: usize,
    height: usize,
    temperature: f64,
}

impl Plate {
    fn draw(rng: &mut Rng) -> Self {
        Self {
            left: rng.below((WIDTH - LARGEST_PLATE) as u32) as usize,
            top: rng.below((HEIGHT - LARGEST_PLATE) as u32) as usize,
            width: 20 + rng.below(60) as usize,
            height: 20 + rng.below(60) as usize,
            temperature: 40.0 + 50.0 * rng.float(),
        }
    }
}

/// Runs `work` on 4 threads, each with the number of its first row and a quarter of the rows, and waits for all.
fn in_bands(grid: &mut [f64], work: impl Fn(usize, &mut [f64]) + Sync) {
    thread::scope(|scope| {
        for (t, band) in grid.chunks_mut(grid.len() / THREADS).enumerate() {
            let work = &work;
            scope.spawn(move || work(t * BAND_ROWS, band));
        }
    });
}

fn row(grid: &[f64], y: usize) -> &[f64] {
    &grid[y * WIDTH..(y + 1) * WIDTH]
}

fn start(plates: &[Plate], first_row: usize, band: &mut [f64]) {
    band.fill(AMBIENT);
    for &Plate { left, top, width, height, temperature } in plates {
        for y in top.max(first_row)..(top + height).min(first_row + BAND_ROWS) {
            let first = (y - first_row) * WIDTH + left;
            band[first..first + width].fill(temperature);
        }
    }
}

/// Fills a band of the next grid from the whole of the current one.
fn step(from: &[f64], conductivity: &[f64], first_row: usize, band: &mut [f64]) {
    for (y, next) in (first_row..).zip(band.chunks_mut(WIDTH)) {
        let current = row(from, y);
        if y == 0 || y == HEIGHT - 1 {
            next.copy_from_slice(current);
            continue;
        }
        let (above, below, conducts) = (row(from, y - 1), row(from, y + 1), row(conductivity, y));
        next[0] = current[0];
        next[WIDTH - 1] = current[WIDTH - 1];
        for x in 1..WIDTH - 1 {
            let heat = current[x];
            let neighbours = above[x] + below[x] + current[x - 1] + current[x + 1];
            next[x] = heat + conducts[x] * (neighbours - 4.0 * heat);
        }
    }
}

fn main() {
    let mut setup = Rng::new(1);
    let conductivity: Vec<f64> = (0..WIDTH * HEIGHT).map(|_| 0.05 + 0.2 * setup.float()).collect();
    let mut from = vec![0.0; WIDTH * HEIGHT];
    let mut to = vec![0.0; WIDTH * HEIGHT];
    let mut row_sums = vec![0.0; HEIGHT];

    run(|i| {
        let mut rng = Rng::new(i);
        let plates: Vec<Plate> = (0..PLATES).map(|_| Plate::draw(&mut rng)).collect();
        in_bands(&mut from, |first_row, band| start(&plates, first_row, band));
        for _ in 0..STEPS {
            in_bands(&mut to, |first_row, band| step(&from, &conductivity, first_row, band));
            mem::swap(&mut from, &mut to);
        }
        in_bands(&mut row_sums, |first_row, sums| {
            for (y, sum) in (first_row..).zip(sums) {
                *sum = row(&from, y).iter().fold(0.0, |sum, heat| sum + heat);
            }
        });

        let mut hash = Hash::default();
        for &sum in &row_sums {
            hash.add_float(sum);
        }
        for &heat in from.iter().step_by(SAMPLE_EVERY) {
            hash.add_float(heat);
        }
        hash.value()
    });
}
