using FiveHead;

const int Blocks = 48;
const int MinBlock = 32_768;
const int BlockSpread = 65_537;
var sources = Sources.Make();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    for (var n = 0; n < Blocks; n++)
    {
        var source = sources[rng.Below(sources.Length)];
        var size = MinBlock + rng.Below(BlockSpread);
        var block = source.AsSpan(rng.Below(Sources.Size - size), size);
        var packed = Huffman.Encode(block);
        if (!block.SequenceEqual(Huffman.Decode(packed, size))) throw new InvalidDataException($"block {n} did not survive");
        hash.AddBytes(packed.AsSpan(0, Huffman.HeaderSize));
        if (i % 8 == 7) hash.AddBytes(packed);
        else hash.AddInt(packed.Length);
    }
    return hash.Value;
});
