using FiveHead;

const int PoolSize = 100_000;
const int Searches = 4000;

var points = Pool.Make(PoolSize, 3).Select(Point.From).ToArray();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var maxFloor = 800 + rng.Below(1200);
    var grid = new Grid(points.Where(p => p.FloorCents <= maxFloor).ToArray());
    var hash = new Hash();
    for (var n = 0; n < Searches; n++)
    {
        var centre = DrawCentre(rng, points);
        var km = 0.5 + rng.Float() * 4.5;
        var k = 5 + rng.Below(16);

        var around = grid.Within(centre, km);
        var impressions = 0L;
        var totalKm = 0.0;
        foreach (var hit in around)
        {
            impressions += hit.Point.Impressions;
            totalKm += Chord.ToKm(hit.Distance);
        }
        hash.AddInt(around.Count);
        hash.AddInt(impressions);
        hash.AddFloat(totalKm);
        foreach (var hit in grid.Nearest(centre, k))
        {
            hash.AddInt(hit.Point.Id);
            hash.AddFloat(Chord.ToKm(hit.Distance));
        }
    }
    return hash.Value;
});

static Centre DrawCentre(Rng rng, Point[] points)
{
    if (rng.Below(8) == 0) return Centre.At(Grid.MinLat + rng.Float() * 30, Grid.MinLon + rng.Float() * 40);
    var near = points[rng.Below(points.Length)];
    return Centre.At(near.Lat + (rng.Float() - 0.5) * 0.1, near.Lon + (rng.Float() - 0.5) * 0.1);
}

internal static class Chord
{
    public const double Radian = 0.017453292519943295;
    private const double EarthKm = 6371.0088;

    public static double SquareFromKm(double km)
    {
        var chord = 2 * Maths.Sin(km / (2 * EarthKm));
        return chord * chord;
    }

    public static double ToKm(double squaredChord)
    {
        var half = Math.Sqrt(squaredChord) / 2;
        var square = half * half;
        return 2 * EarthKm * half * (1 + square * (1.0 / 6 + square * (3.0 / 40)));
    }
}

/// <summary>A place on the unit sphere.</summary>
internal readonly record struct Position(double X, double Y, double Z)
{
    public static Position At(double lat, double lon)
    {
        var cosLat = Maths.Cos(lat * Chord.Radian);
        return new Position(cosLat * Maths.Cos(lon * Chord.Radian), cosLat * Maths.Sin(lon * Chord.Radian), Maths.Sin(lat * Chord.Radian));
    }

    /// <summary>The squared chord; all distances here are, until they are shown.</summary>
    public double DistanceTo(Position other)
    {
        var dx = X - other.X;
        var dy = Y - other.Y;
        var dz = Z - other.Z;
        return dx * dx + dy * dy + dz * dz;
    }
}

internal sealed record Point(Position Position, int Id, double Lat, double Lon, int FloorCents, int Impressions)
{
    public static Point From(Screen s) => new(Position.At(s.Lat, s.Lon), s.Id, s.Lat, s.Lon, s.FloorCents, s.WeeklyImpressions);
}

internal sealed record Centre(Position Position, int Row, int Column, double CosLat)
{
    public static Centre At(double lat, double lon) => new(Position.At(lat, lon), Grid.RowOf(lat), Grid.ColumnOf(lon), Maths.Cos(lat * Chord.Radian));

    /// <summary>The least distance of any point in this ring or a later one.</summary>
    public double RingDistance(int ring)
    {
        if (ring < 2) return 0;
        var chord = CosLat * Maths.Sin((ring - 1) * Grid.CellDegrees * Chord.Radian);
        return chord * chord;
    }
}

internal readonly record struct Hit(Point Point, double Distance)
{
    public bool IsNearerThan(Hit other) => Distance < other.Distance || (Distance == other.Distance && Point.Id < other.Point.Id);
}

internal sealed class Grid
{
    public const double MinLat = 36;
    public const double MinLon = -10;
    public const double CellDegrees = 0.05;
    private const int Rows = 600;
    private const int Columns = 800;

    // Cell c holds points[starts[c]..starts[c + 1]].
    private readonly int[] starts = new int[Rows * Columns + 1];
    private readonly Point[] points;

    public Grid(Point[] unsorted)
    {
        var cells = new int[unsorted.Length];
        for (var i = 0; i < cells.Length; i++)
        {
            cells[i] = RowOf(unsorted[i].Lat) * Columns + ColumnOf(unsorted[i].Lon);
            starts[cells[i]]++;
        }
        // Counts become ends; filling from the back then turns the ends into starts.
        for (var cell = 1; cell < starts.Length; cell++) starts[cell] += starts[cell - 1];
        points = new Point[unsorted.Length];
        for (var i = cells.Length - 1; i >= 0; i--) points[--starts[cells[i]]] = unsorted[i];
    }

    public static int RowOf(double lat) => (int)Math.Floor((lat - MinLat) / CellDegrees);

    public static int ColumnOf(double lon) => (int)Math.Floor((lon - MinLon) / CellDegrees);

    public List<Hit> Within(Centre centre, double km)
    {
        var limit = Chord.SquareFromKm(km);
        var hits = new List<Hit>();
        for (var ring = 0; ring < Columns && centre.RingDistance(ring) <= limit; ring++)
        {
            VisitRing(centre, ring, point =>
            {
                var distance = centre.Position.DistanceTo(point.Position);
                if (distance <= limit) hits.Add(new Hit(point, distance));
            });
        }
        return hits;
    }

    /// <summary>The nearest first.</summary>
    public List<Hit> Nearest(Centre centre, int k)
    {
        var hits = new List<Hit>();
        for (var ring = 0; ring < Columns && centre.RingDistance(ring) <= Limit(); ring++)
        {
            VisitRing(centre, ring, point =>
            {
                var distance = centre.Position.DistanceTo(point.Position);
                if (distance <= Limit()) Insert(hits, new Hit(point, distance), k);
            });
        }
        return hits;

        double Limit() => hits.Count < k ? double.PositiveInfinity : hits[k - 1].Distance;
    }

    /// <summary>Keeps <paramref name="hits"/> sorted and no longer than <paramref name="k"/>.</summary>
    private static void Insert(List<Hit> hits, Hit hit, int k)
    {
        var at = hits.Count;
        while (at > 0 && hit.IsNearerThan(hits[at - 1])) at--;
        hits.Insert(at, hit);
        if (hits.Count > k) hits.RemoveAt(k);
    }

    private void VisitRing(Centre centre, int ring, Action<Point> visit)
    {
        var (top, bottom) = (centre.Row - ring, centre.Row + ring);
        var (left, right) = (centre.Column - ring, centre.Column + ring);
        for (var row = Math.Max(top, 0); row <= Math.Min(bottom, Rows - 1); row++)
        {
            if (row == top || row == bottom)
            {
                VisitCells(row, Math.Max(left, 0), Math.Min(right, Columns - 1), visit);
                continue;
            }
            if (left >= 0) VisitCells(row, left, left, visit);
            if (right < Columns) VisitCells(row, right, right, visit);
        }
    }

    private void VisitCells(int row, int first, int last, Action<Point> visit)
    {
        var from = starts[row * Columns + first];
        var to = starts[row * Columns + last + 1];
        foreach (var point in points.AsSpan(from..to)) visit(point);
    }
}
