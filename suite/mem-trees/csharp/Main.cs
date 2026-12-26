using FiveHead;

// About the same number of nodes for each depth.
(int Depth, int Trees)[] batches = [(4, 16_000), (8, 1240), (12, 100), (16, 8)];
var large = Node.Grow(new Rng(1), 22);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i + 10);
    var hash = new Hash();
    foreach (var (depth, trees) in batches)
    {
        for (var n = 0; n < trees; n++)
        {
            var tree = Node.Grow(rng, depth);
            hash.AddInt(Node.Count(tree));
            hash.Add(Node.Mix(tree));
        }
    }
    for (var n = 0; n < 20; n++) hash.Add(Node.Mix(large.Descend(rng, 8)));
    return hash.Value;
});

internal sealed record Node(int Value, Node? Left, Node? Right)
{
    // Arguments are evaluated from left to right, which is the order of the draws.
    public static Node Grow(Rng rng, int depth) => new(rng.Below(1_000_000), GrowChild(rng, depth), GrowChild(rng, depth));

    private static Node? GrowChild(Rng rng, int parentDepth) =>
        parentDepth == 0 || rng.Below(16) == 0 ? null : Grow(rng, parentDepth - 1);

    public static int Count(Node? node) => node is null ? 0 : 1 + Count(node.Left) + Count(node.Right);

    /// <summary>Depends on every value and on the shape.</summary>
    public static uint Mix(Node? node) => node is null ? 1 : (uint)node.Value + 31 * Mix(node.Left) + 17 * Mix(node.Right);

    /// <summary>Goes down at random, for at most as many steps as given.</summary>
    public Node Descend(Rng rng, int steps)
    {
        var node = this;
        for (var step = 0; step < steps; step++)
        {
            var child = rng.Below(2) == 0 ? node.Left : node.Right;
            if (child is null) break;
            node = child;
        }
        return node;
    }
}
