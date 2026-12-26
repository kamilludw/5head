internal abstract record Node(int Weight, int Order)
{
    public bool IsBefore(Node other) => Weight < other.Weight || (Weight == other.Weight && Order < other.Order);
}

internal sealed record Leaf(int Weight, int Symbol) : Node(Weight, Symbol);

internal sealed record Inner(int Weight, int Order, Node Left, Node Right) : Node(Weight, Order);

/// <summary>A binary heap; the least weight comes first, then the least order.</summary>
internal sealed class Heap
{
    private readonly List<Node> nodes = [];

    public int Count => nodes.Count;

    public void Push(Node node)
    {
        nodes.Add(node);
        var at = nodes.Count - 1;
        while (at > 0)
        {
            var parent = (at - 1) / 2;
            if (!nodes[at].IsBefore(nodes[parent])) return;
            Swap(at, parent);
            at = parent;
        }
    }

    /// <summary>For a heap that is not empty.</summary>
    public Node Pop()
    {
        var last = nodes.Count - 1;
        Swap(0, last);
        var least = nodes[last];
        nodes.RemoveAt(last);
        var at = 0;
        while (true)
        {
            var child = 2 * at + 1;
            if (child >= last) return least;
            if (child + 1 < last && nodes[child + 1].IsBefore(nodes[child])) child++;
            if (!nodes[child].IsBefore(nodes[at])) return least;
            Swap(at, child);
            at = child;
        }
    }

    private void Swap(int a, int b) => (nodes[a], nodes[b]) = (nodes[b], nodes[a]);
}
