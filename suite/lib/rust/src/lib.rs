//! What every suite project shares; see suite/CONTRACT.md.

mod bench;
pub mod math;
pub mod pool;

pub use bench::{Hash, Rng, print_result, run};
