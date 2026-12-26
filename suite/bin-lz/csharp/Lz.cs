using System.Buffers.Binary;

/// <summary>The LZ4 block format.</summary>
internal static class Lz
{
    private const int TableBits = 14;
    private const int MinMatch = 4;
    private const int MaxOffset = 65_535;
    // The format wants the end of a block free of matches.
    private const int LastMatchStart = 12;
    private const int LastLiterals = 5;

    public static ReadOnlySpan<byte> Compress(ReadOnlySpan<byte> input)
    {
        var table = new int[1 << TableBits];
        Array.Fill(table, -1);
        var packed = new Output(input.Length + input.Length / 255 + 16);
        var literals = 0;
        var pos = 0;
        while (pos + LastMatchStart <= input.Length)
        {
            var word = ReadWord(input, pos);
            var slot = word * 2654435761 >> (32 - TableBits);
            var candidate = table[slot];
            table[slot] = pos;
            if (candidate < 0 || pos - candidate > MaxOffset || ReadWord(input, candidate) != word)
            {
                pos++;
                continue;
            }
            var end = pos + MinMatch;
            var offset = pos - candidate;
            while (end + LastLiterals < input.Length && input[end] == input[end - offset]) end++;
            packed.AddSequence(input[literals..pos], offset, end - pos);
            pos = end;
            literals = end;
        }
        packed.AddLiterals(input[literals..], 0);
        return packed.Written;
    }

    private static uint ReadWord(ReadOnlySpan<byte> input, int at) => BinaryPrimitives.ReadUInt32LittleEndian(input[at..]);

    private sealed class Output(int capacity)
    {
        private readonly byte[] bytes = new byte[capacity];
        private int size;

        public ReadOnlySpan<byte> Written => bytes.AsSpan(0, size);

        public void AddSequence(ReadOnlySpan<byte> literals, int offset, int matchLength)
        {
            var extra = matchLength - MinMatch;
            AddLiterals(literals, Math.Min(extra, 15));
            Add(offset);
            Add(offset >> 8);
            if (extra >= 15) AddLength(extra - 15);
        }

        public void AddLiterals(ReadOnlySpan<byte> literals, int matchNibble)
        {
            Add(Math.Min(literals.Length, 15) << 4 | matchNibble);
            if (literals.Length >= 15) AddLength(literals.Length - 15);
            literals.CopyTo(bytes.AsSpan(size));
            size += literals.Length;
        }

        private void AddLength(int length)
        {
            for (; length >= 255; length -= 255) Add(255);
            Add(length);
        }

        private void Add(int value) => bytes[size++] = (byte)value;
    }

    public static ReadOnlySpan<byte> Decompress(ReadOnlySpan<byte> packed, int originalSize)
    {
        var original = new byte[originalSize];
        var size = 0;
        var pos = 0;
        while (true)
        {
            var token = packed[pos++];
            var literals = ReadLength(packed, ref pos, token >> 4);
            packed.Slice(pos, literals).CopyTo(original.AsSpan(size));
            pos += literals;
            size += literals;
            if (pos == packed.Length) return original.AsSpan(0, size);
            var offset = packed[pos] | packed[pos + 1] << 8;
            pos += 2;
            var end = size + MinMatch + ReadLength(packed, ref pos, token & 15);
            // Byte by byte, since a match may overlap what it writes.
            for (; size < end; size++) original[size] = original[size - offset];
        }
    }

    /// <summary>A length that starts with four bits of the token.</summary>
    private static int ReadLength(ReadOnlySpan<byte> packed, ref int pos, int nibble)
    {
        var length = nibble;
        if (nibble < 15) return length;
        byte value;
        do
        {
            value = packed[pos++];
            length += value;
        }
        while (value == 255);
        return length;
    }
}
