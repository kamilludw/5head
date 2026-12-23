use lib::{Hash, Rng, run};

const BODIES: usize = 300;
const STEPS: usize = 80;
const DT: f64 = 0.001;
const SOFTENING: f64 = 0.01;

struct Body {
    x: f64,
    y: f64,
    z: f64,
    vx: f64,
    vy: f64,
    vz: f64,
    mass: f64,
}

fn make_bodies(rng: &mut Rng) -> Vec<Body> {
    let mut bodies: Vec<Body> = (0..BODIES)
        .map(|_| Body {
            x: rng.float() * 20.0 - 10.0,
            y: rng.float() * 20.0 - 10.0,
            z: rng.float() * 20.0 - 10.0,
            vx: rng.float() - 0.5,
            vy: rng.float() - 0.5,
            vz: rng.float() - 0.5,
            mass: 0.1 + rng.float(),
        })
        .collect();
    let (mut px, mut py, mut pz) = (0.0, 0.0, 0.0);
    for b in &bodies {
        px += b.vx * b.mass;
        py += b.vy * b.mass;
        pz += b.vz * b.mass;
    }
    let first = &mut bodies[0];
    first.vx -= px / first.mass;
    first.vy -= py / first.mass;
    first.vz -= pz / first.mass;
    bodies
}

fn advance(bodies: &mut [Body]) {
    let mut rest = &mut *bodies;
    while let Some((a, others)) = rest.split_first_mut() {
        for b in &mut *others {
            let dx = a.x - b.x;
            let dy = a.y - b.y;
            let dz = a.z - b.z;
            let d2 = dx * dx + dy * dy + dz * dz + SOFTENING;
            let pull = DT / (d2 * d2.sqrt());
            a.vx -= dx * b.mass * pull;
            a.vy -= dy * b.mass * pull;
            a.vz -= dz * b.mass * pull;
            b.vx += dx * a.mass * pull;
            b.vy += dy * a.mass * pull;
            b.vz += dz * a.mass * pull;
        }
        rest = others;
    }
    for b in bodies {
        b.x += DT * b.vx;
        b.y += DT * b.vy;
        b.z += DT * b.vz;
    }
}

fn energy(bodies: &[Body]) -> f64 {
    let mut sum = 0.0;
    for (i, a) in bodies.iter().enumerate() {
        sum += 0.5 * a.mass * (a.vx * a.vx + a.vy * a.vy + a.vz * a.vz);
        for b in &bodies[i + 1..] {
            let dx = a.x - b.x;
            let dy = a.y - b.y;
            let dz = a.z - b.z;
            sum -= a.mass * b.mass / (dx * dx + dy * dy + dz * dz + SOFTENING).sqrt();
        }
    }
    sum
}

fn main() {
    run(|i| {
        let mut bodies = make_bodies(&mut Rng::new(i));
        let mut hash = Hash::default();
        hash.add_float(energy(&bodies));
        for _ in 0..STEPS {
            advance(&mut bodies);
        }
        hash.add_float(energy(&bodies));
        for b in &bodies {
            hash.add_float(b.x);
            hash.add_float(b.y);
            hash.add_float(b.z);
        }
        hash.value()
    });
}
