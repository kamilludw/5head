/// <summary>A canonical code: the lengths are all that it takes to know the codes.</summary>
internal static class Code
{
    public const int Symbols = 256;
    public const int MaxBits = 12;

    /// <summary>The number of bits for every symbol; 0 for one that does not occur.</summary>
    public static byte[] FindLengths(int[] counts)
    {
        while (true)
        {
            var lengths = new byte[Symbols];
            SetDepths(BuildTree(counts), 0, lengths);
            if (lengths.Max() <= MaxBits) return lengths;
            counts = Array.ConvertAll(counts, count => (count + 1) / 2);
        }
    }

    /// <summary>For at least one count that is not 0.</summary>
    private static Node BuildTree(int[] counts)
    {
        var heap = new Heap();
        for (var symbol = 0; symbol < counts.Length; symbol++)
        {
            if (counts[symbol] > 0) heap.Push(new Leaf(counts[symbol], symbol));
        }
        for (var order = Symbols; heap.Count > 1; order++)
        {
            var left = heap.Pop();
            var right = heap.Pop();
            heap.Push(new Inner(left.Weight + right.Weight, order, left, right));
        }
        return heap.Pop();
    }

    private static void SetDepths(Node node, int depth, byte[] depths)
    {
        switch (node)
        {
            case Leaf leaf:
                depths[leaf.Symbol] = (byte)Math.Max(depth, 1);
                break;
            case Inner inner:
                SetDepths(inner.Left, depth + 1, depths);
                SetDepths(inner.Right, depth + 1, depths);
                break;
        }
    }

    /// <summary>They count up by length, then by symbol.</summary>
    public static ushort[] Assign(byte[] lengths)
    {
        var codes = new ushort[Symbols];
        var next = 0;
        for (var length = 1; length <= MaxBits; length++)
        {
            next <<= 1;
            for (var symbol = 0; symbol < codes.Length; symbol++)
            {
                if (lengths[symbol] == length) codes[symbol] = (ushort)next++;
            }
        }
        return codes;
    }
}
