using FiveHead;

var graph = new Graph(300_000, new Rng(1));

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i + 10);
    var hash = new Hash();
    for (var n = 0; n < 40_000; n++) graph.Rewire(rng);
    for (var n = 0; n < 4000; n++) graph.Replace(rng);
    for (var n = 0; n < 60; n++)
    {
        var found = graph.Search(graph.RandomNode(rng), 1500);
        var (hub, total) = Graph.FindHub(found);
        hash.AddInt(found.Count);
        hash.AddInt(found[^1].Id);
        hash.AddInt(hub.Id);
        hash.AddInt(total);
    }
    var node = graph.RandomNode(rng);
    for (var step = 0; step < 50_000; step++)
    {
        node = node.RandomNeighbour(rng) ?? graph.RandomNode(rng);
        hash.AddInt(node.Id);
    }
    hash.AddInt(graph.Links);
    hash.AddInt(graph.NextId);
    return hash.Value;
});

internal sealed class Node(int id, int score)
{
    public int Id => id;
    public int Score => score;
    public List<Node> Neighbours { get; } = [];

    /// <summary>The number of the last search that reached this node.</summary>
    public int SeenBy { get; set; }

    public Node? RandomNeighbour(Rng rng) => Neighbours.Count == 0 ? null : Neighbours[rng.Below(Neighbours.Count)];

    /// <summary>The last neighbour moves into the gap.</summary>
    public void RemoveNeighbour(Node neighbour)
    {
        Neighbours[Neighbours.IndexOf(neighbour)] = Neighbours[^1];
        Neighbours.RemoveAt(Neighbours.Count - 1);
    }
}

internal sealed class Graph
{
    private readonly Node[] nodes;
    private int searches;

    public Graph(int size, Rng rng)
    {
        nodes = new Node[size];
        for (var place = 0; place < size; place++) nodes[place] = CreateNode(rng);
        foreach (var node in nodes) LinkRandomly(node, 4, rng);
    }

    public int Links { get; private set; }
    public int NextId { get; private set; }

    public Node RandomNode(Rng rng) => nodes[rng.Below(nodes.Length)];

    public void Rewire(Rng rng)
    {
        var node = RandomNode(rng);
        if (node.RandomNeighbour(rng) is not { } old) return;
        var target = RandomNode(rng);
        Unlink(node, old);
        Link(node, target);
    }

    public void Replace(Rng rng)
    {
        var place = rng.Below(nodes.Length);
        var old = nodes[place];
        foreach (var neighbour in old.Neighbours) neighbour.RemoveNeighbour(old);
        Links -= old.Neighbours.Count;
        nodes[place] = CreateNode(rng);
        LinkRandomly(nodes[place], 8, rng);
    }

    /// <summary>Breadth first; stops at <paramref name="limit"/> nodes.</summary>
    public List<Node> Search(Node start, int limit)
    {
        searches++;
        start.SeenBy = searches;
        List<Node> found = [start];
        for (var next = 0; next < found.Count; next++)
        {
            foreach (var neighbour in found[next].Neighbours)
            {
                if (neighbour.SeenBy == searches) continue;
                neighbour.SeenBy = searches;
                found.Add(neighbour);
                if (found.Count == limit) return found;
            }
        }
        return found;
    }

    /// <summary>The node whose neighbours have the highest total score.</summary>
    public static (Node Hub, int Total) FindHub(List<Node> nodes)
    {
        var (hub, hubTotal) = (nodes[0], -1);
        foreach (var node in nodes)
        {
            var total = 0;
            foreach (var neighbour in node.Neighbours) total += neighbour.Score;
            if (total > hubTotal || total == hubTotal && node.Id < hub.Id) (hub, hubTotal) = (node, total);
        }
        return (hub, hubTotal);
    }

    private Node CreateNode(Rng rng) => new(NextId++, rng.Below(1000));

    private void LinkRandomly(Node node, int times, Rng rng)
    {
        for (var n = 0; n < times; n++) Link(node, RandomNode(rng));
    }

    private void Link(Node a, Node b)
    {
        if (a == b || a.Neighbours.Contains(b)) return;
        a.Neighbours.Add(b);
        b.Neighbours.Add(a);
        Links++;
    }

    private void Unlink(Node a, Node b)
    {
        a.RemoveNeighbour(b);
        b.RemoveNeighbour(a);
        Links--;
    }
}
