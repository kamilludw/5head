/// <summary>The lengths of the codes, four bits each, and then the codes.</summary>
internal static class Huffman
{
    public const int HeaderSize = Code.Symbols / 2;

    public static byte[] Encode(ReadOnlySpan<byte> input)
    {
        var counts = new int[Code.Symbols];
        foreach (var symbol in input) counts[symbol]++;
        var lengths = Code.FindLengths(counts);
        var codes = Code.Assign(lengths);

        var totalBits = 0;
        for (var symbol = 0; symbol < counts.Length; symbol++) totalBits += counts[symbol] * lengths[symbol];
        var output = new byte[HeaderSize + (totalBits + 7) / 8];
        for (var n = 0; n < HeaderSize; n++) output[n] = (byte)(lengths[2 * n] << 4 | lengths[2 * n + 1]);

        var size = HeaderSize;
        var buffer = 0u;
        var pending = 0;
        foreach (var symbol in input)
        {
            var length = lengths[symbol];
            buffer = buffer << length | codes[symbol];
            pending += length;
            while (pending >= 8)
            {
                pending -= 8;
                output[size++] = (byte)(buffer >> pending);
            }
        }
        if (pending > 0) output[size] = (byte)(buffer << (8 - pending));
        return output;
    }

    public static byte[] Decode(ReadOnlySpan<byte> packed, int originalSize)
    {
        var lengths = new byte[Code.Symbols];
        for (var n = 0; n < HeaderSize; n++)
        {
            lengths[2 * n] = (byte)(packed[n] >> 4);
            lengths[2 * n + 1] = (byte)(packed[n] & 15);
        }
        var table = MakeTable(lengths);

        var output = new byte[originalSize];
        var pos = HeaderSize;
        var buffer = 0u;
        var pending = 0;
        for (var n = 0; n < output.Length; n++)
        {
            while (pending < Code.MaxBits)
            {
                buffer = buffer << 8 | (pos < packed.Length ? packed[pos] : 0u);
                pos++;
                pending += 8;
            }
            var entry = table[buffer >> (pending - Code.MaxBits) & ((1 << Code.MaxBits) - 1)];
            output[n] = (byte)(entry >> 4);
            pending -= entry & 15;
        }
        return output;
    }

    /// <summary>For every 12 bits the symbol they start with, and in the low four bits the length of its code.</summary>
    private static ushort[] MakeTable(byte[] lengths)
    {
        var table = new ushort[1 << Code.MaxBits];
        var codes = Code.Assign(lengths);
        for (var symbol = 0; symbol < codes.Length; symbol++)
        {
            var length = lengths[symbol];
            if (length == 0) continue;
            var free = Code.MaxBits - length;
            table.AsSpan(codes[symbol] << free, 1 << free).Fill((ushort)(symbol << 4 | length));
        }
        return table;
    }
}
