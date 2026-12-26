/// <summary>Edges are stored in pairs: edge <c>e ^ 1</c> is the reverse of edge <c>e</c> and holds its flow.</summary>
internal sealed class FlowNetwork
{
    private const int Unreached = -1;

    private readonly record struct Edge(int To, int Residual, int Cost);

    private readonly List<Edge> edges = [];
    private readonly List<int>[] adjacency;
    private readonly int[] potentials;
    private int[] levels = [];
    // Per node, the first edge that the current blocking flow has not used up.
    private int[] nextEdge = [];

    public FlowNetwork(int nodes)
    {
        adjacency = new List<int>[nodes];
        for (var node = 0; node < nodes; node++) adjacency[node] = [];
        potentials = new int[nodes];
    }

    public int AddEdge(int from, int to, int capacity, int cost)
    {
        var id = edges.Count;
        edges.Add(new Edge(to, capacity, cost));
        edges.Add(new Edge(from, 0, -cost));
        adjacency[from].Add(id);
        adjacency[to].Add(id + 1);
        return id;
    }

    public int FlowOf(int id) => edges[id ^ 1].Residual;

    /// <summary>Sends as much as possible from source to sink, at the lowest cost for that amount. Costs must not be negative.</summary>
    public (int Flow, int Cost) MinCostMaxFlow(int source, int sink)
    {
        var flow = 0;
        var cost = 0;
        while (RaisePotentials(source, sink))
        {
            var pushed = 0;
            while (AssignLevels(source, sink))
            {
                nextEdge = new int[adjacency.Length];
                pushed += Push(source, sink, int.MaxValue);
            }
            flow += pushed;
            cost += pushed * (potentials[sink] - potentials[source]);
        }
        return (flow, cost);
    }

    private int ReducedCost(int from, Edge edge) => edge.Cost + potentials[from] - potentials[edge.To];

    /// <summary>Makes the shortest paths to the sink free under reduced costs. False if the sink is out of reach.</summary>
    private bool RaisePotentials(int source, int sink)
    {
        var distances = new int[adjacency.Length];
        Array.Fill(distances, int.MaxValue);
        distances[source] = 0;
        List<List<int>> buckets = [[source]];
        for (var distance = 0; distance < buckets.Count && distance < distances[sink]; distance++)
        {
            var bucket = buckets[distance];
            // The bucket grows during the loop when an edge is free.
            for (var i = 0; i < bucket.Count; i++)
            {
                var node = bucket[i];
                if (distances[node] != distance) continue;
                foreach (var id in adjacency[node])
                {
                    var edge = edges[id];
                    if (edge.Residual == 0) continue;
                    var next = distance + ReducedCost(node, edge);
                    if (next >= distances[edge.To]) continue;
                    distances[edge.To] = next;
                    while (buckets.Count <= next) buckets.Add([]);
                    buckets[next].Add(edge.To);
                }
            }
        }
        var limit = distances[sink];
        if (limit == int.MaxValue) return false;
        for (var node = 0; node < potentials.Length; node++) potentials[node] += Math.Min(distances[node], limit);
        return true;
    }

    /// <summary>Numbers the nodes by steps from the source over free edges. False if none lead to the sink.</summary>
    private bool AssignLevels(int source, int sink)
    {
        levels = new int[adjacency.Length];
        Array.Fill(levels, Unreached);
        levels[source] = 0;
        var queue = new Queue<int>([source]);
        while (queue.TryDequeue(out var node))
        {
            foreach (var id in adjacency[node])
            {
                var edge = edges[id];
                if (edge.Residual == 0 || levels[edge.To] != Unreached || ReducedCost(node, edge) != 0) continue;
                levels[edge.To] = levels[node] + 1;
                queue.Enqueue(edge.To);
            }
        }
        return levels[sink] != Unreached;
    }

    /// <summary>Sends up to <paramref name="limit"/> from the node to the sink along free edges, one level at a time.</summary>
    private int Push(int node, int sink, int limit)
    {
        if (node == sink) return limit;
        var ids = adjacency[node];
        var pushed = 0;
        for (; nextEdge[node] < ids.Count; nextEdge[node]++)
        {
            var id = ids[nextEdge[node]];
            var edge = edges[id];
            if (edge.Residual == 0 || levels[edge.To] != levels[node] + 1 || ReducedCost(node, edge) != 0) continue;
            var amount = Push(edge.To, sink, Math.Min(limit - pushed, edge.Residual));
            edges[id] = edge with { Residual = edge.Residual - amount };
            var reverse = edges[id ^ 1];
            edges[id ^ 1] = reverse with { Residual = reverse.Residual + amount };
            pushed += amount;
            if (pushed == limit) break;
        }
        return pushed;
    }
}
