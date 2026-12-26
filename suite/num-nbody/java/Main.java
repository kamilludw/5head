import lib.Bench;
import lib.Hash;
import lib.Rng;

static final int BODIES = 300;
static final int STEPS = 80;
static final double TIME_STEP = 0.001;
static final double SOFTENING = 0.01;

static final class Body {
    double x;
    double y;
    double z;
    double vx;
    double vy;
    double vz;
    final double mass;

    Body(Rng rng) {
        x = rng.nextFloat() * 20 - 10;
        y = rng.nextFloat() * 20 - 10;
        z = rng.nextFloat() * 20 - 10;
        vx = rng.nextFloat() - 0.5;
        vy = rng.nextFloat() - 0.5;
        vz = rng.nextFloat() - 0.5;
        mass = 0.1 + rng.nextFloat();
    }
}

static Body[] makeBodies(Rng rng) {
    var bodies = new Body[BODIES];
    for (int n = 0; n < BODIES; n++) bodies[n] = new Body(rng);

    double px = 0;
    double py = 0;
    double pz = 0;
    for (var body : bodies) {
        px += body.vx * body.mass;
        py += body.vy * body.mass;
        pz += body.vz * body.mass;
    }
    var first = bodies[0];
    first.vx -= px / first.mass;
    first.vy -= py / first.mass;
    first.vz -= pz / first.mass;
    return bodies;
}

static void advance(Body[] bodies) {
    for (int i = 0; i < bodies.length; i++) {
        var a = bodies[i];
        for (int j = i + 1; j < bodies.length; j++) {
            var b = bodies[j];
            double dx = a.x - b.x;
            double dy = a.y - b.y;
            double dz = a.z - b.z;
            double d2 = dx * dx + dy * dy + dz * dz + SOFTENING;
            double pull = TIME_STEP / (d2 * Math.sqrt(d2));
            a.vx -= dx * b.mass * pull;
            a.vy -= dy * b.mass * pull;
            a.vz -= dz * b.mass * pull;
            b.vx += dx * a.mass * pull;
            b.vy += dy * a.mass * pull;
            b.vz += dz * a.mass * pull;
        }
    }
    for (var body : bodies) {
        body.x += TIME_STEP * body.vx;
        body.y += TIME_STEP * body.vy;
        body.z += TIME_STEP * body.vz;
    }
}

static double energy(Body[] bodies) {
    double sum = 0;
    for (int i = 0; i < bodies.length; i++) {
        var a = bodies[i];
        sum += 0.5 * a.mass * (a.vx * a.vx + a.vy * a.vy + a.vz * a.vz);
        for (int j = i + 1; j < bodies.length; j++) {
            var b = bodies[j];
            double dx = a.x - b.x;
            double dy = a.y - b.y;
            double dz = a.z - b.z;
            sum -= a.mass * b.mass / Math.sqrt(dx * dx + dy * dy + dz * dz + SOFTENING);
        }
    }
    return sum;
}

void main(String[] args) {
    Bench.run(args, i -> {
        var bodies = makeBodies(new Rng(i));
        var hash = new Hash();
        hash.addFloat(energy(bodies));
        for (int step = 0; step < STEPS; step++) advance(bodies);
        hash.addFloat(energy(bodies));
        for (var body : bodies) {
            hash.addFloat(body.x);
            hash.addFloat(body.y);
            hash.addFloat(body.z);
        }
        return hash.value();
    });
}
