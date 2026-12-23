use lib::math::{cos, exp, ln, sin};
use lib::pool::{hash_screen, hourly_impressions, make_pool};
use lib::{Hash, Rng, run};

fn main() {
    run(|i| {
        let mut hash = Hash::default();
        let mut rng = Rng::new(i);
        for _ in 0..20_000 {
            let x = (rng.float() - 0.5) * 40.0;
            for y in [sin(x), cos(x), exp(x), ln(x.abs() + 1e-9)] {
                hash.add_float(y);
            }
        }
        let bytes: Vec<u8> = (0..rng.below(1000)).map(|_| rng.below(256) as u8).collect();
        hash.add_bytes(&bytes);
        for screen in &make_pool(2000, i) {
            hash_screen(&mut hash, screen);
            for n in hourly_impressions(screen) {
                hash.add_int(n.into());
            }
        }
        hash.value()
    });
}
