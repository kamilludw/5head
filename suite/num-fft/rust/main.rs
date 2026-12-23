use std::f64::consts::TAU;

use lib::math::{cos, sin};
use lib::{Hash, Rng, run};

const SIGNAL: usize = 65_536;
const MATRIX: usize = 256;
const BLOCK: usize = 64;

struct Fft {
    size: usize,
    cosines: Vec<f64>,
    sines: Vec<f64>,
}

impl Fft {
    /// `size` must be a power of two.
    fn new(size: usize) -> Self {
        let angle = |k: usize| TAU * k as f64 / size as f64;
        Self {
            size,
            cosines: (0..size / 2).map(|k| cos(angle(k))).collect(),
            sines: (0..size / 2).map(|k| sin(angle(k))).collect(),
        }
    }

    fn forward(&self, re: &mut [f64], im: &mut [f64]) {
        self.transform(re, im, -1.0);
    }

    fn inverse(&self, re: &mut [f64], im: &mut [f64]) {
        self.transform(re, im, 1.0);
        for x in re.iter_mut().chain(im) {
            *x /= self.size as f64;
        }
    }

    fn transform(&self, re: &mut [f64], im: &mut [f64], sign: f64) {
        let n = self.size;
        reverse_bits(re);
        reverse_bits(im);
        let mut half = 1;
        while half < n {
            let stride = n / (2 * half);
            for start in (0..n).step_by(2 * half) {
                for k in 0..half {
                    let wr = self.cosines[k * stride];
                    let wi = sign * self.sines[k * stride];
                    let a = start + k;
                    let b = a + half;
                    let tr = wr * re[b] - wi * im[b];
                    let ti = wr * im[b] + wi * re[b];
                    re[b] = re[a] - tr;
                    im[b] = im[a] - ti;
                    re[a] += tr;
                    im[a] += ti;
                }
            }
            half *= 2;
        }
    }
}

/// Moves every element to the index with its bits in reverse order.
fn reverse_bits(values: &mut [f64]) {
    let n = values.len();
    let mut j = 0;
    for i in 1..n {
        let mut bit = n >> 1;
        while j & bit != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j |= bit;
        if i < j {
            values.swap(i, j);
        }
    }
}

fn low_pass(fft: &Fft, re: &mut [f64], cutoff: usize) {
    let n = re.len();
    let mut im = vec![0.0; n];
    fft.forward(re, &mut im);
    for k in cutoff + 1..n - cutoff {
        re[k] = 0.0;
        im[k] = 0.0;
    }
    fft.inverse(re, &mut im);
}

/// The product of two `n` x `n` matrices, stored row by row.
fn multiply(a: &[f64], b: &[f64], n: usize) -> Vec<f64> {
    let mut c = vec![0.0; n * n];
    for block_i in (0..n).step_by(BLOCK) {
        for block_k in (0..n).step_by(BLOCK) {
            for block_j in (0..n).step_by(BLOCK) {
                for i in block_i..block_i + BLOCK {
                    for k in block_k..block_k + BLOCK {
                        let factor = a[i * n + k];
                        for j in block_j..block_j + BLOCK {
                            c[i * n + j] += factor * b[k * n + j];
                        }
                    }
                }
            }
        }
    }
    c
}

fn noise(rng: &mut Rng, length: usize) -> Vec<f64> {
    (0..length).map(|_| rng.float() - 0.5).collect()
}

fn main() {
    let fft = Fft::new(SIGNAL);

    run(|i| {
        let mut rng = Rng::new(i);
        let mut hash = Hash::default();
        for _ in 0..3 {
            let mut signal = noise(&mut rng, SIGNAL);
            low_pass(&fft, &mut signal, 1 + rng.below(SIGNAL as u32 / 2 - 1) as usize);
            for x in signal {
                hash.add_float(x);
            }
        }
        let a = noise(&mut rng, MATRIX * MATRIX);
        let b = noise(&mut rng, MATRIX * MATRIX);
        for x in multiply(&a, &b, MATRIX) {
            hash.add_float(x);
        }
        hash.value()
    });
}
