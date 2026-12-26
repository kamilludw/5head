using FiveHead;

const int Depots = 3;
const int Destinations = 50;
const int Pairs = 24;

var network = Network.Make();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    for (var n = 0; n < Depots; n++)
    {
        var tree = network.Dijkstra(rng.Below(Network.Junctions));
        foreach (var cost in tree.Costs) hash.AddInt(cost);
        for (var m = 0; m < Destinations; m++) HashPath(hash, tree.PathTo(rng.Below(Network.Junctions)));
    }
    for (var n = 0; n < Pairs; n++)
    {
        var route = network.AStar(rng.Below(Network.Junctions), rng.Below(Network.Junctions));
        hash.AddInt(route.Cost);
        hash.AddInt(route.Settled);
        HashPath(hash, route.Path);
    }
    return hash.Value;
});

static void HashPath(Hash hash, List<int> path)
{
    hash.AddInt(path.Count);
    foreach (var node in path) hash.AddInt(node);
}

internal readonly record struct Position(int X, int Y)
{
    public double DistanceTo(Position other)
    {
        double dx = X - other.X;
        double dy = Y - other.Y;
        return Math.Sqrt(dx * dx + dy * dy);
    }
}

internal readonly record struct Road(int From, int To, int Cost);

internal sealed record Route(int Cost, int Settled, List<int> Path);

internal readonly record struct Entry(int Priority, int Node)
{
    public bool IsBefore(Entry other) => Priority < other.Priority || (Priority == other.Priority && Node < other.Node);
}

/// <summary>A binary heap with the lowest entry on top.</summary>
internal sealed class Queue
{
    private readonly List<Entry> items = [];

    public void Push(Entry item)
    {
        var i = items.Count;
        items.Add(item);
        while (i > 0)
        {
            var parent = (i - 1) / 2;
            if (!item.IsBefore(items[parent])) break;
            items[i] = items[parent];
            i = parent;
        }
        items[i] = item;
    }

    public bool TryPop(out Entry top)
    {
        if (items.Count == 0)
        {
            top = default;
            return false;
        }
        top = items[0];
        var last = items[^1];
        items.RemoveAt(items.Count - 1);
        if (items.Count > 0) SiftDown(last);
        return true;
    }

    /// <summary>Puts the item in the place of the top and lets it sink.</summary>
    private void SiftDown(Entry item)
    {
        var i = 0;
        while (true)
        {
            var child = 2 * i + 1;
            if (child >= items.Count) break;
            if (child + 1 < items.Count && items[child + 1].IsBefore(items[child])) child++;
            if (!items[child].IsBefore(item)) break;
            items[i] = items[child];
            i = child;
        }
        items[i] = item;
    }
}

/// <summary>The cheapest ways from one junction to all others.</summary>
internal sealed class Tree
{
    private const int Unreached = int.MaxValue;

    private readonly int source;
    private readonly int[] previous;

    public Tree(int source, int junctions)
    {
        this.source = source;
        previous = new int[junctions];
        Costs = new int[junctions];
        Array.Fill(Costs, Unreached);
        Costs[source] = 0;
    }

    public int[] Costs { get; }

    /// <summary>Whether this way to <paramref name="end"/> is the cheapest so far.</summary>
    public bool TryImprove(int end, int cost, int from)
    {
        if (cost >= Costs[end]) return false;
        Costs[end] = cost;
        previous[end] = from;
        return true;
    }

    /// <summary>From the source to the target, both included; empty if there is no way.</summary>
    public List<int> PathTo(int target)
    {
        if (Costs[target] == Unreached) return [];
        var path = new List<int> { target };
        for (var node = target; node != source;)
        {
            node = previous[node];
            path.Add(node);
        }
        path.Reverse();
        return path;
    }
}

/// <summary>The roads that leave junction n are those from <c>firstRoad[n]</c> up to <c>firstRoad[n + 1]</c>.</summary>
internal sealed class Network(Position[] positions, int[] firstRoad, int[] ends, int[] costs)
{
    public const int Junctions = Side * Side;

    private const int Side = 200;
    private const int Spacing = 250;
    private const int MainEvery = 20;
    private const int MainPace = 2;

    public static Network Make()
    {
        var rng = new Rng(1);
        var positions = new Position[Junctions];
        for (var node = 0; node < Junctions; node++)
            positions[node] = new Position(Spacing * (node % Side) + rng.Below(151), Spacing * (node / Side) + rng.Below(151));
        var roads = DrawRoads(rng, positions);

        var firstRoad = new int[Junctions + 1];
        foreach (var road in roads) firstRoad[road.From + 1]++;
        for (var node = 0; node < Junctions; node++) firstRoad[node + 1] += firstRoad[node];
        var next = firstRoad[..];
        var ends = new int[roads.Count];
        var costs = new int[roads.Count];
        foreach (var road in roads)
        {
            var slot = next[road.From]++;
            ends[slot] = road.To;
            costs[slot] = road.Cost;
        }
        return new Network(positions, firstRoad, ends, costs);
    }

    private static List<Road> DrawRoads(Rng rng, Position[] positions)
    {
        var roads = new List<Road>();
        for (var row = 0; row < Side; row++)
        {
            for (var column = 0; column < Side; column++)
            {
                var node = row * Side + column;
                var hasRight = column + 1 < Side;
                var hasLower = row + 1 < Side;
                if (hasRight) Connect(node, node + 1, 3, row % MainEvery == 0);
                if (hasLower) Connect(node, node + Side, 3, column % MainEvery == 0);
                if (hasRight && hasLower) Connect(node, node + Side + 1, 17, false);
            }
        }
        return roads;

        void Connect(int a, int b, int missing, bool isMain)
        {
            var fate = isMain ? missing : rng.Below(20);
            if (fate < missing) return;
            var pace = isMain ? MainPace : 3 + rng.Below(4);
            var cost = (int)Math.Ceiling(positions[a].DistanceTo(positions[b])) * pace;
            if (fate != 19) roads.Add(new Road(a, b, cost));
            if (fate != 18) roads.Add(new Road(b, a, cost));
        }
    }

    public Tree Dijkstra(int source)
    {
        var tree = new Tree(source, Junctions);
        var queue = new Queue();
        queue.Push(new Entry(0, source));
        while (queue.TryPop(out var entry))
        {
            var (cost, node) = entry;
            if (cost > tree.Costs[node]) continue;
            for (var road = firstRoad[node]; road < firstRoad[node + 1]; road++)
            {
                var through = cost + costs[road];
                if (tree.TryImprove(ends[road], through, node)) queue.Push(new Entry(through, ends[road]));
            }
        }
        return tree;
    }

    public Route AStar(int source, int target)
    {
        var tree = new Tree(source, Junctions);
        var isSettled = new bool[Junctions];
        var settled = 0;
        var queue = new Queue();
        queue.Push(new Entry(Bound(source), source));
        while (queue.TryPop(out var entry))
        {
            var node = entry.Node;
            if (isSettled[node]) continue;
            isSettled[node] = true;
            settled++;
            if (node == target) break;
            for (var road = firstRoad[node]; road < firstRoad[node + 1]; road++)
            {
                var through = tree.Costs[node] + costs[road];
                if (tree.TryImprove(ends[road], through, node)) queue.Push(new Entry(through + Bound(ends[road]), ends[road]));
            }
        }
        return new Route(tree.Costs[target], settled, tree.PathTo(target));

        int Bound(int node) => MainPace * (int)Math.Floor(positions[node].DistanceTo(positions[target]));
    }
}
