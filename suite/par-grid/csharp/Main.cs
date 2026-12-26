using FiveHead;

const int Width = 1_280;
const int Height = 1_024;
const int Steps = 40;
const int Threads = 4;
const int Plates = 64;
const int LargestPlate = 80;
const double Ambient = 20;
const int SampleEvery = 101;

var conductivity = MakeConductivity();
var from = new double[Width * Height];
var to = new double[Width * Height];
var rowSums = new double[Height];

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var plates = new Plate[Plates];
    for (var n = 0; n < plates.Length; n++) plates[n] = DrawPlate(rng);

    InBands((firstRow, endRow) => Start(from, plates, firstRow, endRow));
    for (var step = 0; step < Steps; step++)
    {
        InBands((firstRow, endRow) => Step(from, to, conductivity, firstRow, endRow));
        (from, to) = (to, from);
    }
    InBands((firstRow, endRow) =>
    {
        for (var y = firstRow; y < endRow; y++) rowSums[y] = Sum(Row(from, y));
    });

    var hash = new Hash();
    foreach (var sum in rowSums) hash.AddFloat(sum);
    for (var cell = 0; cell < from.Length; cell += SampleEvery) hash.AddFloat(from[cell]);
    return hash.Value;
});

static double[] MakeConductivity()
{
    var rng = new Rng(1);
    var conductivity = new double[Width * Height];
    for (var cell = 0; cell < conductivity.Length; cell++) conductivity[cell] = 0.05 + 0.2 * rng.Float();
    return conductivity;
}

static Plate DrawPlate(Rng rng) => new(
    rng.Below(Width - LargestPlate), rng.Below(Height - LargestPlate), 20 + rng.Below(60), 20 + rng.Below(60), 40 + 50 * rng.Float());

// Runs the work on 4 threads, each with a quarter of the rows, and waits for all of them.
static void InBands(Action<int, int> work) =>
    Parallel.For(0, Threads, t => work(t * Height / Threads, (t + 1) * Height / Threads));

static Span<double> Row(double[] grid, int y) => grid.AsSpan(y * Width, Width);

static void Start(double[] grid, Plate[] plates, int firstRow, int endRow)
{
    for (var y = firstRow; y < endRow; y++) Row(grid, y).Fill(Ambient);
    foreach (var (left, top, width, height, temperature) in plates)
    {
        for (var y = Math.Max(top, firstRow); y < Math.Min(top + height, endRow); y++) Row(grid, y).Slice(left, width).Fill(temperature);
    }
}

static void Step(double[] from, double[] to, double[] conductivity, int firstRow, int endRow)
{
    for (var y = firstRow; y < endRow; y++)
    {
        var current = Row(from, y);
        var next = Row(to, y);
        if (y is 0 or Height - 1)
        {
            current.CopyTo(next);
            continue;
        }
        var above = Row(from, y - 1);
        var below = Row(from, y + 1);
        var conducts = Row(conductivity, y);
        next[0] = current[0];
        next[^1] = current[^1];
        for (var x = 1; x < Width - 1; x++)
        {
            var heat = current[x];
            var neighbours = above[x] + below[x] + current[x - 1] + current[x + 1];
            next[x] = heat + conducts[x] * (neighbours - 4 * heat);
        }
    }
}

static double Sum(ReadOnlySpan<double> row)
{
    var sum = 0.0;
    foreach (var heat in row) sum += heat;
    return sum;
}

/// <summary>A rectangle that starts out hotter than the rest.</summary>
internal readonly record struct Plate(int Left, int Top, int Width, int Height, double Temperature);
