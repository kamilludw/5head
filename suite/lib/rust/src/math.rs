//! Plain series, so that every language returns the same bits. Good to about 1e-14.

use std::f64::consts::{LN_2, PI};

pub fn sin(x: f64) -> f64 {
    let mut r = x - 2.0 * PI * (x / (2.0 * PI) + 0.5).floor();
    if r > PI / 2.0 {
        r = PI - r;
    } else if r < -PI / 2.0 {
        r = -PI - r;
    }
    let r2 = r * r;
    let mut sum = 1.0;
    let mut n = 20.0;
    while n >= 2.0 {
        sum = 1.0 - r2 / (n * (n + 1.0)) * sum;
        n -= 2.0;
    }
    r * sum
}

pub fn cos(x: f64) -> f64 {
    sin(x + PI / 2.0)
}

pub fn exp(x: f64) -> f64 {
    let k = (x / LN_2 + 0.5).floor() as i32;
    let r = x - f64::from(k) * LN_2;
    let mut sum = 1.0;
    let mut n = 14.0;
    while n >= 1.0 {
        sum = 1.0 + r / n * sum;
        n -= 1.0;
    }
    for _ in 0..k {
        sum *= 2.0;
    }
    for _ in k..0 {
        sum /= 2.0;
    }
    sum
}

/// For `x > 0`.
pub fn ln(x: f64) -> f64 {
    let mut k = 0.0;
    let mut m = x;
    while m > 1.5 {
        m /= 2.0;
        k += 1.0;
    }
    while m < 0.75 {
        m *= 2.0;
        k -= 1.0;
    }
    let z = (m - 1.0) / (m + 1.0);
    let z2 = z * z;
    let mut sum = 0.0;
    let mut n = 25.0;
    while n >= 1.0 {
        sum = 1.0 / n + z2 * sum;
        n -= 2.0;
    }
    2.0 * z * sum + k * LN_2
}
