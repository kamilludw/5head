using FiveHead;

const int Dimensions = 8;
const int Points = 60_000;
const int Centres = 24;
const int Clusters = 16;
const int Steps = 10;

var points = MakePoints();

Bench.Run(args, i =>
{
    var hash = new Hash();
    var centroids = ChooseStart(new Rng((uint)i), points);
    var clusters = new int[Points];
    int[] counts = [];
    for (var step = 0; step < Steps; step++)
    {
        var (total, changes) = Assign(points, centroids, clusters);
        counts = MoveCentroids(points, clusters, centroids);
        hash.AddFloat(total);
        hash.AddInt(changes);
    }
    foreach (var x in centroids) hash.AddFloat(x);
    foreach (var count in counts) hash.AddInt(count);
    foreach (var cluster in clusters) hash.AddInt(cluster);
    return hash.Value;
});

// The coordinates of point n. Centroids are stored in the same way.
static Span<double> At(double[] points, int n) => points.AsSpan(n * Dimensions, Dimensions);

static double[] MakePoints()
{
    var rng = new Rng(1);
    var centres = new double[Centres * Dimensions];
    for (var n = 0; n < centres.Length; n++) centres[n] = rng.Float() * 10;
    var points = new double[Points * Dimensions];
    for (var p = 0; p < Points; p++)
    {
        var centre = At(centres, rng.Below(Centres));
        var point = At(points, p);
        for (var d = 0; d < Dimensions; d++)
        {
            var noise = (rng.Float() + rng.Float() + rng.Float() - 1.5) * 2;
            point[d] = centre[d] + noise;
        }
    }
    return points;
}

static double[] ChooseStart(Rng rng, double[] points)
{
    var chosen = new List<int>();
    while (chosen.Count < Clusters)
    {
        var p = rng.Below(Points);
        if (!chosen.Contains(p)) chosen.Add(p);
    }
    var centroids = new double[Clusters * Dimensions];
    foreach (var (c, p) in chosen.Index()) At(points, p).CopyTo(At(centroids, c));
    return centroids;
}

static double SquaredDistance(ReadOnlySpan<double> a, ReadOnlySpan<double> b)
{
    var sum = 0.0;
    for (var d = 0; d < a.Length; d++)
    {
        var delta = a[d] - b[d];
        sum += delta * delta;
    }
    return sum;
}

// Updates the cluster of every point.
static (double Total, int Changes) Assign(double[] points, double[] centroids, int[] clusters)
{
    var total = 0.0;
    var changes = 0;
    for (var p = 0; p < clusters.Length; p++)
    {
        var point = At(points, p);
        var nearest = 0;
        var least = double.PositiveInfinity;
        for (var c = 0; c < Clusters; c++)
        {
            var distance = SquaredDistance(point, At(centroids, c));
            if (distance >= least) continue;
            least = distance;
            nearest = c;
        }
        total += least;
        if (clusters[p] == nearest) continue;
        clusters[p] = nearest;
        changes++;
    }
    return (total, changes);
}

// Returns the number of points in each cluster.
static int[] MoveCentroids(double[] points, int[] clusters, double[] centroids)
{
    var sums = new double[Clusters * Dimensions];
    var counts = new int[Clusters];
    for (var p = 0; p < clusters.Length; p++)
    {
        var c = clusters[p];
        counts[c]++;
        var sum = At(sums, c);
        var point = At(points, p);
        for (var d = 0; d < Dimensions; d++) sum[d] += point[d];
    }
    for (var c = 0; c < Clusters; c++)
    {
        if (counts[c] == 0) continue;
        var sum = At(sums, c);
        var centroid = At(centroids, c);
        for (var d = 0; d < Dimensions; d++) centroid[d] = sum[d] / counts[c];
    }
    return counts;
}
