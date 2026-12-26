using FiveHead;

const int SourceSize = 12_000_000;
const int WindowSize = 4_000_000;
const int ClassCount = 11;
var source = Source.Make(new Rng(1), SourceSize);

Bench.Run(args, i =>
{
    var start = new Rng((uint)i).Below(SourceSize - WindowSize + 1);
    var codePoints = Utf.DecodeUtf8(source.AsSpan(start, WindowSize), out var replacements);
    var counts = CountClasses(codePoints);
    var utf16 = Utf.EncodeUtf16(codePoints);
    var utf8 = Utf.Utf16ToUtf8(utf16);

    var hash = new Hash();
    hash.AddInt(replacements);
    foreach (var count in counts) hash.AddInt(count);
    hash.AddInt(utf16.Length);
    if (i % 8 == 7) hash.AddBytes(utf8);
    else hash.AddInt(utf8.Length);
    return hash.Value;
});

static int[] CountClasses(ReadOnlySpan<uint> codePoints)
{
    var counts = new int[ClassCount];
    foreach (var codePoint in codePoints) counts[ClassOf(codePoint)]++;
    return counts;
}

static int ClassOf(uint codePoint) => codePoint switch
{
    ' ' => 0,
    >= '0' and <= '9' => 1,
    >= 'A' and <= 'Z' => 2,
    >= 'a' and <= 'z' => 3,
    < 0x80 => 4,
    < 0x100 => 5,
    < 0x800 => 6,
    Utf.Replacement => 7,
    >= 0xe000 and <= 0xf8ff => 8,
    < 0x10000 => 9,
    _ => 10,
};
