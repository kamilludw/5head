using FiveHead;

const int Bodies = 300;
const int Steps = 80;
const double TimeStep = 0.001;
const double Softening = 0.01;

Bench.Run(args, i =>
{
    var bodies = MakeBodies(new Rng((uint)i));
    var hash = new Hash();
    hash.AddFloat(Energy(bodies));
    for (var step = 0; step < Steps; step++) Advance(bodies);
    hash.AddFloat(Energy(bodies));
    foreach (var body in bodies)
    {
        hash.AddFloat(body.X);
        hash.AddFloat(body.Y);
        hash.AddFloat(body.Z);
    }
    return hash.Value;
});

static Body[] MakeBodies(Rng rng)
{
    var bodies = new Body[Bodies];
    for (var n = 0; n < bodies.Length; n++) bodies[n] = new Body(rng);

    var (px, py, pz) = (0.0, 0.0, 0.0);
    foreach (var body in bodies)
    {
        px += body.Vx * body.Mass;
        py += body.Vy * body.Mass;
        pz += body.Vz * body.Mass;
    }
    ref var first = ref bodies[0];
    first.Vx -= px / first.Mass;
    first.Vy -= py / first.Mass;
    first.Vz -= pz / first.Mass;
    return bodies;
}

static void Advance(Body[] bodies)
{
    for (var i = 0; i < bodies.Length; i++)
    {
        ref var a = ref bodies[i];
        for (var j = i + 1; j < bodies.Length; j++)
        {
            ref var b = ref bodies[j];
            var dx = a.X - b.X;
            var dy = a.Y - b.Y;
            var dz = a.Z - b.Z;
            var d2 = dx * dx + dy * dy + dz * dz + Softening;
            var pull = TimeStep / (d2 * Math.Sqrt(d2));
            a.Vx -= dx * b.Mass * pull;
            a.Vy -= dy * b.Mass * pull;
            a.Vz -= dz * b.Mass * pull;
            b.Vx += dx * a.Mass * pull;
            b.Vy += dy * a.Mass * pull;
            b.Vz += dz * a.Mass * pull;
        }
    }
    foreach (ref var body in bodies.AsSpan())
    {
        body.X += TimeStep * body.Vx;
        body.Y += TimeStep * body.Vy;
        body.Z += TimeStep * body.Vz;
    }
}

static double Energy(Body[] bodies)
{
    var sum = 0.0;
    for (var i = 0; i < bodies.Length; i++)
    {
        ref readonly var a = ref bodies[i];
        sum += 0.5 * a.Mass * (a.Vx * a.Vx + a.Vy * a.Vy + a.Vz * a.Vz);
        for (var j = i + 1; j < bodies.Length; j++)
        {
            ref readonly var b = ref bodies[j];
            var dx = a.X - b.X;
            var dy = a.Y - b.Y;
            var dz = a.Z - b.Z;
            sum -= a.Mass * b.Mass / Math.Sqrt(dx * dx + dy * dy + dz * dz + Softening);
        }
    }
    return sum;
}

/// <summary>Fields are initialised in the order written, which is the order of the draws.</summary>
internal struct Body(Rng rng)
{
    public double X = rng.Float() * 20 - 10;
    public double Y = rng.Float() * 20 - 10;
    public double Z = rng.Float() * 20 - 10;
    public double Vx = rng.Float() - 0.5;
    public double Vy = rng.Float() - 0.5;
    public double Vz = rng.Float() - 0.5;
    public readonly double Mass = 0.1 + rng.Float();
}
