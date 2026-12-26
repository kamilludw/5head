using FiveHead;

const int TrainingRows = 50_000;
const int Epochs = 4;
const int Bins = 10;

var rows = SparseRows.Generate();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var startRate = 0.05 + rng.Float() * 0.15;
    var decay = rng.Float() * 0.001;
    var model = new Model(new double[Layout.Count]);
    var order = Enumerable.Range(0, TrainingRows).ToArray();
    var hash = new Hash();
    var step = 0;
    for (var epoch = 0; epoch < Epochs; epoch++)
    {
        Shuffle(order, rng);
        foreach (var row in order)
        {
            model.Learn(rows, row, startRate / (1 + (double)step / TrainingRows), decay);
            step++;
        }
        var (logLoss, right) = Evaluate(model, rows);
        hash.AddFloat(logLoss);
        hash.AddInt(right);
    }
    foreach (var bin in Calibrate(model, rows))
    {
        hash.AddInt(bin.Rows);
        hash.AddInt(bin.Accepted);
        hash.AddFloat(bin.Predicted);
    }
    foreach (var weight in model.Weights) hash.AddFloat(weight);
    return hash.Value;
});

static void Shuffle(int[] order, Rng rng)
{
    for (var k = order.Length - 1; k > 0; k--)
    {
        var other = rng.Below(k + 1);
        (order[k], order[other]) = (order[other], order[k]);
    }
}

static (double LogLoss, int Right) Evaluate(Model model, SparseRows rows)
{
    var loss = 0.0;
    var right = 0;
    for (var row = TrainingRows; row < rows.Count; row++)
    {
        var p = model.Predict(rows, row);
        var accepted = rows.IsAccepted(row);
        loss -= Maths.Ln(Math.Max(accepted ? p : 1 - p, 1e-15));
        if (p >= 0.5 == accepted) right++;
    }
    return (loss / (rows.Count - TrainingRows), right);
}

static Bin[] Calibrate(Model model, SparseRows rows)
{
    var bins = new Bin[Bins];
    for (var row = TrainingRows; row < rows.Count; row++)
    {
        var p = model.Predict(rows, row);
        ref var bin = ref bins[Math.Min(Bins - 1, (int)(p * Bins))];
        bin.Rows++;
        if (rows.IsAccepted(row)) bin.Accepted++;
        bin.Predicted += p;
    }
    return bins;
}

internal struct Bin
{
    public int Rows;
    public int Accepted;
    public double Predicted;
}

internal static class Layout
{
    public const int Tags = 32;
    public const int Numeric = 2;

    /// <summary>Values per field: country, venue, hour, weekday, format, category, city, campaign, creative, screen.</summary>
    public static readonly int[] FieldSizes = [12, 16, 24, 7, 5, 24, 120, 500, 2000, 10_000];
    public static readonly int FirstTag = 1 + FieldSizes.Sum();
    public static readonly int Count = FirstTag + Tags + Numeric;
}

internal readonly record struct Entry(int Feature, double Value);

internal sealed class Model(double[] weights)
{
    public ReadOnlySpan<double> Weights => weights;

    public static double Sigmoid(double x) => 1 / (1 + Maths.Exp(-x));

    public double Predict(SparseRows rows, int row)
    {
        var features = rows.Features(row);
        var values = rows.Values(row);
        var score = 0.0;
        for (var k = 0; k < features.Length; k++) score += weights[features[k]] * values[k];
        return Sigmoid(score);
    }

    public void Learn(SparseRows rows, int row, double rate, double decay)
    {
        var slope = Predict(rows, row) - (rows.IsAccepted(row) ? 1 : 0);
        var features = rows.Features(row);
        var values = rows.Values(row);
        for (var k = 0; k < features.Length; k++)
        {
            ref var weight = ref weights[features[k]];
            weight -= rate * (slope * values[k] + decay * weight);
        }
    }
}

/// <summary>Row r has the entries starts[r] up to starts[r + 1].</summary>
internal sealed class SparseRows
{
    private const int GeneratedRows = 60_000;

    private readonly int[] starts;
    private readonly int[] features;
    private readonly double[] values;
    private readonly bool[] accepted;

    private SparseRows(List<List<Entry>> rows, bool[] accepted)
    {
        starts = new int[rows.Count + 1];
        foreach (var (r, row) in rows.Index()) starts[r + 1] = starts[r] + row.Count;
        features = [.. rows.SelectMany(row => row).Select(entry => entry.Feature)];
        values = [.. rows.SelectMany(row => row).Select(entry => entry.Value)];
        this.accepted = accepted;
    }

    public int Count => accepted.Length;

    public bool IsAccepted(int row) => accepted[row];

    public ReadOnlySpan<int> Features(int row) => features.AsSpan(starts[row]..starts[row + 1]);

    public ReadOnlySpan<double> Values(int row) => values.AsSpan(starts[row]..starts[row + 1]);

    public static SparseRows Generate()
    {
        var weightRng = new Rng(1);
        var hidden = new double[Layout.Count];
        for (var f = 0; f < hidden.Length; f++) hidden[f] = (weightRng.Float() + weightRng.Float() + weightRng.Float() - 1.5) * 1.2;

        var rng = new Rng(2);
        var rows = new List<List<Entry>>();
        var accepted = new bool[GeneratedRows];
        for (var r = 0; r < GeneratedRows; r++)
        {
            var row = DrawEntries(rng);
            rows.Add(row);
            var score = 0.0;
            foreach (var (feature, value) in row) score += hidden[feature] * value;
            accepted[r] = rng.Float() < Model.Sigmoid(score);
        }
        return new SparseRows(rows, accepted);
    }

    private static List<Entry> DrawEntries(Rng rng)
    {
        List<Entry> entries = [new Entry(0, 1)];
        var first = 1;
        foreach (var size in Layout.FieldSizes)
        {
            var u = rng.Float();
            entries.Add(new Entry(first + (int)(u * u * size), 1));
            first += size;
        }
        var start = rng.Below(Layout.Tags);
        var count = rng.Below(5);
        for (var k = 0; k < count; k++) entries.Add(new Entry(Layout.FirstTag + (start + 7 * k) % Layout.Tags, 1));
        for (var n = 0; n < Layout.Numeric; n++) entries.Add(new Entry(Layout.FirstTag + Layout.Tags + n, rng.Float() * 2 - 1));
        return entries;
    }
}
