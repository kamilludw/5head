using FiveHead;

const int Tours = 8;
const int StopCount = 250;
const int MinScreens = 300;

// GroupBy keeps the order in which the pool first mentions the cities.
var cities = Pool.Make(20_000, 3).GroupBy(screen => screen.City).Select(city => city.ToArray()).Where(city => city.Length >= MinScreens).Select(ToStops).ToArray();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    for (var n = 0; n < Tours; n++)
    {
        var stops = DrawStops(rng, cities[rng.Below(cities.Length)]);
        var tour = new Tour(new Distances(stops));
        hash.AddInt(tour.Length());
        tour.Improve();
        hash.AddInt(tour.TwoOptMoves);
        hash.AddInt(tour.OrOptMoves);
        hash.AddInt(tour.Length());
        foreach (var stop in tour.Order) hash.AddInt(stops[stop].Id);
    }
    return hash.Value;
});

static Stop[] ToStops(Screen[] screens)
{
    const double MetresPerDegree = 111_320;
    const double Radian = 0.017453292519943295;
    var (lat0, lon0) = (screens[0].Lat, screens[0].Lon);
    var cosLat = Maths.Cos(lat0 * Radian);
    return Array.ConvertAll(screens, screen => new Stop(
        screen.Id,
        (int)Math.Floor((screen.Lon - lon0) * MetresPerDegree * cosLat + 0.5),
        (int)Math.Floor((screen.Lat - lat0) * MetresPerDegree + 0.5)));
}

static Stop[] DrawStops(Rng rng, Stop[] city)
{
    var stops = city[..];
    for (var n = 0; n < StopCount; n++)
    {
        var other = n + rng.Below(stops.Length - n);
        (stops[n], stops[other]) = (stops[other], stops[n]);
    }
    return stops[..StopCount];
}

/// <summary>A screen and its place in metres from the first screen of its city.</summary>
internal readonly record struct Stop(int Id, int X, int Y);

internal sealed class Distances
{
    private readonly int[] metres;

    public Distances(Stop[] stops)
    {
        Size = stops.Length;
        metres = new int[Size * Size];
        for (var from = 0; from < Size; from++)
        {
            for (var to = 0; to < Size; to++)
            {
                double dx = stops[from].X - stops[to].X;
                double dy = stops[from].Y - stops[to].Y;
                metres[from * Size + to] = (int)Math.Floor(Math.Sqrt(dx * dx + dy * dy) + 0.5);
            }
        }
    }

    public int Size { get; }

    public int Between(int a, int b) => metres[a * Size + b];
}

/// <summary>A closed tour, improved step by step.</summary>
internal sealed class Tour(Distances distances)
{
    private const int MoveLimit = 120;
    private const int LongestRun = 3;

    /// <summary>The first stop never moves.</summary>
    private readonly int[] order = VisitNearest(distances);

    public IReadOnlyList<int> Order => order;

    public int TwoOptMoves { get; private set; }

    public int OrOptMoves { get; private set; }

    private int Moves => TwoOptMoves + OrOptMoves;

    private static int[] VisitNearest(Distances distances)
    {
        var order = new int[distances.Size];
        var isVisited = new bool[distances.Size];
        isVisited[0] = true;
        for (var n = 1; n < order.Length; n++)
        {
            var (nearest, least) = (0, int.MaxValue);
            for (var stop = 0; stop < order.Length; stop++)
            {
                var distance = distances.Between(order[n - 1], stop);
                if (!isVisited[stop] && distance < least) (nearest, least) = (stop, distance);
            }
            order[n] = nearest;
            isVisited[nearest] = true;
        }
        return order;
    }

    public int Length()
    {
        var length = 0;
        for (var i = 0; i < order.Length; i++) length += distances.Between(At(i), At(i + 1));
        return length;
    }

    public void Improve()
    {
        while (true)
        {
            var before = Moves;
            TwoOpt();
            OrOpt();
            if (Moves == before || Moves == MoveLimit) return;
        }
    }

    /// <summary>The stop at a position; the last is followed by the first.</summary>
    private int At(int position) => order[position == order.Length ? 0 : position];

    private void TwoOpt()
    {
        for (var i = 0; i < order.Length; i++)
        {
            for (var j = i + 2; j < order.Length; j++)
            {
                if (Moves == MoveLimit) return;
                var (a, b) = (At(i), At(i + 1));
                var (c, d) = (At(j), At(j + 1));
                var now = distances.Between(a, b) + distances.Between(c, d);
                if (distances.Between(a, c) + distances.Between(b, d) >= now) continue;
                Array.Reverse(order, i + 1, j - i);
                TwoOptMoves++;
            }
        }
    }

    private void OrOpt()
    {
        for (var length = 1; length <= LongestRun; length++)
        {
            for (var start = 1; start + length <= order.Length; start++)
            {
                if (Moves == MoveLimit) return;
                if (MoveRun(start, length)) OrOptMoves++;
            }
        }
    }

    /// <summary>Moves the run to where it adds least to the tour, if that is a gain.</summary>
    private bool MoveRun(int start, int length)
    {
        var end = start + length;
        var (before, first) = (At(start - 1), At(start));
        var (last, after) = (At(end - 1), At(end));
        var least = distances.Between(before, first) + distances.Between(last, after) - distances.Between(before, after);
        (int Position, bool IsTurned)? best = null;
        for (var i = 0; i < order.Length; i++)
        {
            if (i >= start - 1 && i < end) continue;
            var (from, to) = (At(i), At(i + 1));
            var leg = distances.Between(from, to);
            var added = distances.Between(from, first) + distances.Between(last, to) - leg;
            if (added < least) (least, best) = (added, (i, false));
            var addedTurned = distances.Between(from, last) + distances.Between(first, to) - leg;
            if (addedTurned < least) (least, best) = (addedTurned, (i, true));
        }
        if (best is not var (target, isTurned)) return false;

        // Turning the run and what it passes over swaps the two, but leaves both backwards.
        int landing;
        if (target < start)
        {
            landing = target + 1;
            Array.Reverse(order, landing, end - landing);
            Array.Reverse(order, landing + length, start - landing);
        }
        else
        {
            landing = target + 1 - length;
            Array.Reverse(order, start, target + 1 - start);
            Array.Reverse(order, start, landing - start);
        }
        if (!isTurned) Array.Reverse(order, landing, length);
        return true;
    }
}
