using FiveHead;

const int LogSize = 5_242_880;
const int TextSize = 4_194_304;
const int BlockSize = 262_144;
var log = Log.Make(LogSize);

Bench.Run(args, i =>
{
    var start = new Rng((uint)i).Below(LogSize - TextSize + 1);
    var hash = new Hash();
    for (var from = start; from < start + TextSize; from += BlockSize)
    {
        var block = log.AsSpan(from, BlockSize);
        var packed = Lz.Compress(block);
        if (!Lz.Decompress(packed, block.Length).SequenceEqual(block)) throw new InvalidDataException($"the block at {from} did not survive");
        if (i % 8 == 7) hash.AddBytes(packed);
        else hash.AddInt(packed.Length);
    }
    return hash.Value;
});
